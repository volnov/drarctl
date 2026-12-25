require "digest/sha256"
require "http/client"
require "http/formdata"
require "json"
require "log"
require "openssl"
require "uri"

require "./error"
require "./cache"
require "./http_cache"
require "./session"
require "./version"

module Drar
  # The page size a list reads unless a flag or a caller names one.
  DEFAULT_PAGE_SIZE = 30

  # The largest page size the list endpoints accept in one request.
  MAX_PAGE_SIZE = 100

  # The answer to `POST /api/oauth/device/code`.
  struct DeviceCode
    getter device_code : String
    getter user_code : String
    getter verification_uri : String
    getter verification_uri_complete : String?
    getter expires_in : Int32
    getter interval : Int32
    getter message : String?

    def initialize(
      @device_code : String,
      @user_code : String,
      @verification_uri : String,
      @verification_uri_complete : String? = nil,
      @expires_in : Int32 = 900,
      @interval : Int32 = 5,
      @message : String? = nil,
    )
    end

    # Reads a device-code response, refusing one that leaves out a field the
    # polling loop needs.
    def self.from_json(body : String) : DeviceCode
      json = JSON.parse(body)
      device_code = json["device_code"]?.try(&.as_s?)
      user_code = json["user_code"]?.try(&.as_s?)
      verification_uri = json["verification_uri"]?.try(&.as_s?)

      unless device_code && user_code && verification_uri
        raise Drar::Error.new("the API returned an incomplete device code")
      end

      new(
        device_code: device_code,
        user_code: user_code,
        verification_uri: normalize_uri(verification_uri),
        verification_uri_complete: json["verification_uri_complete"]?.try(&.as_s?).try { |uri| normalize_uri(uri) },
        expires_in: integer(json["expires_in"]?) || 900,
        interval: integer(json["interval"]?) || 5,
        message: json["message"]?.try(&.as_s?),
      )
    end

    private def self.normalize_uri(uri : String) : String
      return uri if uri.starts_with?("http://") || uri.starts_with?("https://")

      "https://#{uri}"
    end

    # What to show the user when the API sent no complete link of its own.
    def complete_link : String
      if complete = @verification_uri_complete
        return complete
      end

      separator = @verification_uri.includes?('?') ? "&" : "?"
      "#{@verification_uri}#{separator}user_code=#{URI.encode_path_segment(@user_code)}"
    end

    private def self.integer(value : JSON::Any?) : Int32?
      value.try(&.as_i?) || value.try(&.as_s?).try(&.to_i32?)
    end
  end

  # The answer to a successful `POST /api/oauth/token`.
  struct Tokens
    getter access_token : String
    getter refresh_token : String?
    getter token_type : String?
    getter expires_in : Int32?
    getter scope : String?

    def initialize(
      @access_token : String,
      @refresh_token : String? = nil,
      @token_type : String? = nil,
      @expires_in : Int32? = nil,
      @scope : String? = nil,
    )
    end

    def self.from_json(json : JSON::Any) : Tokens
      access_token = json["access_token"]?.try(&.as_s?)
      raise Drar::Error.new("the API returned no access token") unless access_token

      new(
        access_token: access_token,
        refresh_token: json["refresh_token"]?.try(&.as_s?),
        token_type: json["token_type"]?.try(&.as_s?),
        expires_in: json["expires_in"]?.try(&.as_i?) || json["expires_in"]?.try(&.as_s?).try(&.to_i32?),
        scope: json["scope"]?.try(&.as_s?),
      )
    end
  end

  # One page of records from a list endpoint.
  struct Page
    getter records : Array(JSON::Any)
    getter total_count : Int32
    getter total_pages : Int32
    getter page : Int32

    def initialize(
      @records : Array(JSON::Any),
      @total_count : Int32,
      @total_pages : Int32,
      @page : Int32 = 1,
    )
    end

    # Reads either the Grape envelope (`results`/`total_count`/`total_pages`)
    # or a defensively handled `data`/`meta` shape.
    def self.parse(body : String, page : Int32 = 1, per_page : Int32 = DEFAULT_PAGE_SIZE) : Page
      json = JSON.parse(body)
      per_page = 1 if per_page <= 0

      return bare_page(json, page, per_page) unless json.as_h?

      records = records_from(json)
      total_count = total_count_from(json, records)
      total_pages = total_pages_from(json, total_count, per_page)

      Page.new(records, total_count, total_pages, page)
    end

    private def self.bare_page(json : JSON::Any, page : Int32, per_page : Int32) : Page
      records = json.as_a? || [] of JSON::Any
      total_pages = records.empty? ? 0 : ((records.size + per_page - 1) // per_page)

      Page.new(records, records.size, total_pages, page)
    end

    private def self.records_from(json : JSON::Any) : Array(JSON::Any)
      data = json["data"]?

      if list = json["results"]?.try(&.as_a?)
        list
      elsif list = data.try(&.as_a?)
        list
      elsif nested = data.try(&.as_h?)
        nested["records"]?.try(&.as_a?) || nested["items"]?.try(&.as_a?) || nested["results"]?.try(&.as_a?) || [] of JSON::Any
      else
        [] of JSON::Any
      end
    end

    private def self.total_count_from(json : JSON::Any, records : Array(JSON::Any)) : Int32
      meta = json["meta"]?.try(&.as_h?)
      integer(meta.try(&.["total_count"]?)) ||
        integer(json["total_count"]?) ||
        integer(json["total"]?) ||
        records.size
    end

    private def self.total_pages_from(json : JSON::Any, total_count : Int32, per_page : Int32) : Int32
      meta = json["meta"]?.try(&.as_h?)
      integer(meta.try(&.["total_pages"]?)) ||
        integer(json["total_pages"]?) ||
        (total_count == 0 ? 0 : ((total_count + per_page - 1) // per_page))
    end

    private def self.integer(value : JSON::Any?) : Int32?
      if number = value.try(&.as_i64?)
        return number.to_i32 if Int32::MIN <= number <= Int32::MAX
        return
      end

      value.try(&.as_s?).try(&.to_i32?)
    end
  end

  # Client for the DrukArmy API.
  #
  # It signs in with the OAuth 2.0 Device Authorization Grant and then reads
  # requests, fulfillment requests, fulfillment reports and the account's
  # notifications. Tokens live in a `Session`, which keeps them in the session
  # file under the XDG state directory when it is given one.
  class Client
    DEVICE_CODE_PATH              = "/api/oauth/device/code"
    TOKEN_PATH                    = "/api/oauth/token"
    REVOKE_PATH                   = "/api/oauth/revoke"
    ME_PATH                       = "/api/oauth/me"
    REQUESTS_PATH                 = "/api/requests"
    USER_PRINTERS_PATH            = "/api/user_printers"
    PRINTER_MANUFACTURERS_PATH    = "/api/printers/manufacturers"
    PRINTER_MODELS_PATH           = "/api/printers/models"
    FULFILLMENT_REQUESTS_PATH     = "/api/fulfillment_requests"
    FULFILLMENT_REPORTS_PATH      = "/api/fulfillment_reports"
    ATTACHMENTS_PATH              = "/api/attachments"
    DISCUSSION_THREADS_PATH       = "/api/discussion_threads"
    DISCUSSION_ANSWERS_PATH       = "/api/discussion_answers"
    DISCUSSION_COMMENTS_PATH      = "/api/discussion_comments"
    MY_NOTIFICATIONS_PATH         = "/api/my/notifications"
    MY_USER_NOTIFICATIONS_PATH    = "/api/my/user_notifications"
    MY_NOTIFICATION_SETTINGS_PATH = "/api/my/settings/notifications"

    DEVICE_CODE_GRANT = "urn:ietf:params:oauth:grant-type:device_code"

    CONNECT_TIMEOUT = 10.seconds
    READ_TIMEOUT    = 60.seconds

    # Header names whose values are credentials: a trace shows them redacted.
    SENSITIVE_HEADERS = %w[
      authorization proxy-authorization cookie set-cookie
      x-api-key x-auth-token api-key
    ]

    # Local uploads are capped at the API's 100 MB bound. Report images have no
    # API size rule, but the CLI refuses 100 MB-or-larger files to bound uploads.
    ATTACHMENT_MAX_BYTES = 100_i64 * 1024 * 1024

    # The media types the API accepts for fulfillment request quality checks
    # and fulfillment report images, keyed by lowercase extension.
    ATTACHMENT_CONTENT_TYPES = {
      ".avif" => "image/avif",
      ".bmp"  => "image/bmp",
      ".gif"  => "image/gif",
      ".heic" => "image/heic",
      ".heif" => "image/heif",
      ".ico"  => "image/vnd.microsoft.icon",
      ".jpeg" => "image/jpeg",
      ".jpg"  => "image/jpeg",
      ".png"  => "image/png",
      ".svg"  => "image/svg+xml",
      ".tif"  => "image/tiff",
      ".tiff" => "image/tiff",
      ".webp" => "image/webp",
      ".avi"  => "video/x-msvideo",
      ".flv"  => "video/x-flv",
      ".m2ts" => "video/mp2t",
      ".mkv"  => "video/x-matroska",
      ".mov"  => "video/quicktime",
      ".mp4"  => "video/mp4",
      ".mts"  => "video/mp2t",
      ".qt"   => "video/quicktime",
      ".ts"   => "video/mp2t",
      ".webm" => "video/webm",
      ".weba" => "audio/webm",
    }

    # The image content types fulfillment report images accept.
    ATTACHMENT_IMAGE_CONTENT_TYPES = ATTACHMENT_CONTENT_TYPES.values.select(&.starts_with?("image/")).uniq!

    # The content type for a local attachment filename, or `nil` when its
    # extension is not one the API accepts.
    def self.attachment_content_type(filename : String) : String?
      ATTACHMENT_CONTENT_TYPES[File.extname(filename).downcase]?
    end

    # The content type for a local image filename, or `nil` when its extension
    # is not one the API accepts for images.
    def self.image_attachment_content_type(filename : String) : String?
      content_type = attachment_content_type(filename)
      content_type if content_type && ATTACHMENT_IMAGE_CONTENT_TYPES.includes?(content_type)
    end

    # Checks a local upload before any request: supported extension, readable
    # file, non-empty and under the API's size limit. Returns its content type.
    # With *images_only*, video and audio extensions are refused too.
    def self.validate_attachment_file(path : String, *, images_only : Bool = false) : String
      content_type = images_only ? image_attachment_content_type(path) : attachment_content_type(path)
      raise Error.new("the file #{path} has an unsupported file type") unless content_type

      info = begin
        File.info?(path)
      rescue File::Error
        nil
      end
      raise Error.new("the file #{path} needs a readable file") unless info && info.file?

      size = begin
        File.open(path, "rb", &.size)
      rescue File::Error
        raise Error.new("the file #{path} needs a readable file")
      end
      raise Error.new("the file #{path} is empty") if size == 0
      if size >= ATTACHMENT_MAX_BYTES
        raise Error.new("the file #{path} must be smaller than 100 MB")
      end

      content_type
    end

    getter api_url : String
    getter session : Session
    getter user_agent : String

    @host : String
    @port : Int32
    @tls : Bool
    @base_path : String
    @http : HTTP::Client?

    # Builds a client for *api_url*, with *session* holding the tokens.
    # With *insecure*, an HTTPS connection does not verify the certificate.
    def initialize(
      @api_url : String,
      @session : Session = Session.new,
      @user_agent : String = Drar.user_agent,
      *,
      @insecure : Bool = false,
      @cache : Cache? = nil,
    )
      uri = URI.parse(@api_url)
      scheme = uri.scheme || "https"
      host = uri.host
      raise ArgumentError.new("the API URL needs a host: #{@api_url.inspect}") unless host

      @host = host
      @tls = scheme == "https"
      @port = uri.port || (@tls ? 443 : 80)
      @base_path = uri.path.rstrip('/')
    end

    # Asks the API for a device and user code.
    def start_device_flow(client_id : String, scope : String) : DeviceCode
      response = raw_exec("POST", DEVICE_CODE_PATH, form: {
        "client_id" => client_id,
        "scope"     => scope,
      })
      if error = Error.from_response(response)
        raise error
      end

      DeviceCode.from_json(response.body)
    end

    # Polls the token endpoint once. Raises `OAuthError` while the user has not
    # approved the code yet, so the caller decides how long to keep asking.
    def poll_token(device_code : String, client_id : String) : Tokens
      token_request({
        "grant_type"  => DEVICE_CODE_GRANT,
        "device_code" => device_code,
        "client_id"   => client_id,
      })
    end

    # Refreshes the access token with the session's refresh token.
    #
    # A failed refresh keeps the session: the refresh token may still be good,
    # and `auth logout` can still revoke it. Clearing it would turn one network
    # hiccup into a new sign-in and throw away the long-lived token.
    def refresh! : Nil
      token = @session.refresh_token!
      form = {
        "grant_type"    => "refresh_token",
        "refresh_token" => token,
      }
      if client_id = @session.client_id
        form["client_id"] = client_id
      end

      tokens = begin
        token_request(form)
      rescue ex : NetworkError
        raise MissingCredentialError.new("the session could not be refreshed: run 'drarctl auth login'", cause: ex)
      rescue ex : ServerError
        raise MissingCredentialError.new("the API failed to refresh the session: run 'drarctl auth login'", cause: ex)
      rescue ex : OAuthError | ClientError
        raise MissingCredentialError.new("the API refused the refresh token: run 'drarctl auth login'", cause: ex)
      rescue ex : Drar::Error
        raise MissingCredentialError.new("the session could not be refreshed: run 'drarctl auth login'", cause: ex)
      end

      # Outside the rescues: a file that cannot be written says so, instead of
      # passing for an expired session.
      @session.store(tokens.access_token, tokens.refresh_token, tokens.expires_in)
    end

    # Revokes the session's refresh token, and forgets the tokens either way.
    #
    # Logout is the one command that must not fail: it already did what the user
    # asked by forgetting the tokens, so a refused, unreachable or unreadable
    # session is only traced. A session file that cannot be unlocked is still
    # removed, which is the point of logging out.
    # Returns whether the tokens are gone from disk as well as from memory.
    def logout! : Bool
      begin
        revoke
      ensure
        removed = @session.forget
      end

      removed
    end

    # Tells the API the token is no longer wanted. Everything here is traced
    # rather than raised: logout must not fail over the network or a file.
    private def revoke : Nil
      token = begin
        @session.refresh_token || @session.access_token
      rescue ex : Drar::Error
        Log.debug { "the session could not be read: #{ex.message}" }
        nil
      end

      return unless token

      begin
        response = raw_exec("POST", REVOKE_PATH, form: {"token" => token})
        if error = Error.from_response(response)
          Log.debug { "revoke refused: #{error.message}" }
        end
      rescue ex : Drar::Error
        Log.debug { "revoke failed: #{ex.message}" }
      end
    end

    # `GET /api/oauth/me`.
    def me : JSON::Any
      JSON.parse(auth_request("GET", ME_PATH).body)
    end

    # `GET /api/oauth/me` with *token*, without refreshing or changing the
    # session. `auth status` uses it to check a stored token in place.
    def verify_token(token : String) : JSON::Any
      response = raw_exec("GET", ME_PATH, authorization: "Bearer #{token}")
      if error = Error.from_response(response)
        raise error
      end

      JSON.parse(response.body)
    end

    # `GET /api/user_printers`: one page of the printers registered on the
    # account. *filters* are sent as query parameters beside `page` and
    # `per_page`.
    def printers(
      page : Int32 = 1,
      per_page : Int32 = DEFAULT_PAGE_SIZE,
      filters : Hash(String, String) = {} of String => String,
    ) : Page
      list(USER_PRINTERS_PATH, page, per_page, filters)
    rescue JSON::ParseException
      raise Error.new("the API returned no printer list")
    end

    # `GET /api/requests`: one page of the request pool. *filters* are sent as
    # query parameters beside `page` and `per_page`, under the API's own names.
    def requests(
      page : Int32 = 1,
      per_page : Int32 = DEFAULT_PAGE_SIZE,
      filters : Hash(String, String) = {} of String => String,
    ) : Page
      list(REQUESTS_PATH, page, per_page, filters)
    end

    # `POST /api/user_printers`: adds a printer to the account.
    def create_printer(fields : Hash(String, _) = {} of String => String?) : JSON::Any
      json = json_payload(fields, include_nil: true)
      response = auth_request("POST", USER_PRINTERS_PATH, json: json)
      JSON.parse(response.body)
    end

    def create_printer(**fields) : JSON::Any
      create_printer(fields.transform_keys(&.to_s).transform_values { |v| v })
    end

    # `PUT /api/user_printers/:id`: updates a printer, sending only the given fields.
    def update_printer(id : String | Int32, fields : Hash(String, _) = {} of String => String?) : JSON::Any
      json = json_payload(fields)
      response = auth_request("PUT", "#{USER_PRINTERS_PATH}/#{URI.encode_path_segment(id.to_s)}", json: json)
      JSON.parse(response.body)
    end

    def update_printer(id : String | Int32, **fields) : JSON::Any
      update_printer(id, fields.transform_keys(&.to_s).transform_values { |v| v })
    end

    # `PUT /api/user_printers/status/:id`: changes a printer's status.
    def printer_status(id : String | Int32, status : String) : JSON::Any
      body = {"status" => status}.to_json
      response = auth_request("PUT", "#{USER_PRINTERS_PATH}/status/#{URI.encode_path_segment(id.to_s)}", json: body)
      JSON.parse(response.body)
    end

    def add_printer(*args, **kwargs)
      create_printer(*args, **kwargs)
    end

    def new_printer(*args, **kwargs)
      create_printer(*args, **kwargs)
    end

    def create_user_printer(*args, **kwargs)
      create_printer(*args, **kwargs)
    end

    def add_user_printer(*args, **kwargs)
      create_printer(*args, **kwargs)
    end

    def edit_printer(*args, **kwargs)
      update_printer(*args, **kwargs)
    end

    def update_user_printer(*args, **kwargs)
      update_printer(*args, **kwargs)
    end

    def status_printer(*args, **kwargs)
      printer_status(*args, **kwargs)
    end

    def change_printer_status(*args, **kwargs)
      printer_status(*args, **kwargs)
    end

    def set_printer_status(*args, **kwargs)
      printer_status(*args, **kwargs)
    end

    def update_printer_status(*args, **kwargs)
      printer_status(*args, **kwargs)
    end

    # `DELETE /api/user_printers/:id`: removes a printer.
    def delete_printer(id : String | Int32) : JSON::Any
      response = auth_request("DELETE", "#{USER_PRINTERS_PATH}/#{URI.encode_path_segment(id.to_s)}")
      JSON.parse(response.body)
    rescue JSON::ParseException
      JSON.parse(%({"success":true}))
    end

    # `GET /api/printers/manufacturers`: the printer manufacturers catalog,
    # cached by its HTTP headers when the client has a cache. *refresh* reads
    # the API again.
    def printer_manufacturers(refresh : Bool = false) : Array(JSON::Any)
      body = auth_request("GET", PRINTER_MANUFACTURERS_PATH, cacheable: true, refresh: refresh).body
      json = JSON.parse(body)
      manufacturers = json.as_a? || json["results"]?.try(&.as_a?)

      manufacturers || raise Error.new("the API returned no manufacturer list")
      # An empty catalog is not kept: the API may have answered before the
      # data was ready.
      invalidate_cache(PRINTER_MANUFACTURERS_PATH) if manufacturers.empty?
      manufacturers
    rescue JSON::ParseException
      raise Error.new("the API returned no manufacturer list")
    end

    # The whole printer model catalog, read page by page and cached by its
    # HTTP headers when the client has a cache. *refresh* reads the API again.
    def printer_model_catalog(refresh : Bool = false) : Array(JSON::Any)
      records = [] of JSON::Any
      total = 0
      cursor = 0_i64

      loop do
        page = printer_models(cursor, MAX_PAGE_SIZE, cacheable: true, refresh: refresh)
        total = page.total_count if records.empty?
        records.concat(page.records)
        break if page.records.empty?
        break if page.records.size < MAX_PAGE_SIZE
        break if total > 0 && records.size >= total

        last_id = page.records.last["id"]?.try(&.as_i64?)
        break unless last_id

        cursor = last_id
      end

      # An empty catalog is not kept: the API may have answered before the
      # data was ready.
      invalidate_cache(PRINTER_MODELS_PATH) if records.empty?
      records
    end

    # `GET /api/printers/models`: one page of the printer model catalog.
    # *since* is an anchor ID (only models with a larger id are returned),
    # *limit* is the page size, and *filters* carries the API's own parameters
    # (`manufacturer`, `q`, `sort`, `type`). The catalog reader marks its pages
    # *cacheable*; a direct page read follows the response headers only.
    def printer_models(
      since : Int64 = 0_i64,
      limit : Int32 = DEFAULT_PAGE_SIZE,
      filters : Hash(String, String) = {} of String => String,
      *,
      cacheable : Bool = false,
      refresh : Bool = false,
    ) : Page
      params = {"limit" => limit.to_s}
      params["since"] = since.to_s unless since == 0
      filters.each do |name, value|
        next if name == "limit" || name == "since"

        params[name] = value
      end

      response = auth_request(
        "GET",
        PRINTER_MODELS_PATH,
        params: params,
        cacheable: cacheable,
        refresh: refresh,
      )
      Page.parse(response.body, 1, limit)
    rescue JSON::ParseException
      raise Error.new("the API returned no model list")
    end

    private def json_payload(fields : Hash(String, _), *, include_nil : Bool = false) : String
      hash = {} of String => JSON::Any
      fields.each do |key, value|
        next if value.nil? && !include_nil
        hash[key.to_s] = json_value(key.to_s, value)
      end
      hash.to_json
    end

    # One field as JSON: nil is an explicit null when the caller keeps it, and
    # ids and sizes written as strings become numbers.
    private def json_value(key : String, value) : JSON::Any
      case value
      when Nil     then JSON::Any.new(nil)
      when Int32   then JSON::Any.new(value)
      when Int64   then JSON::Any.new(value)
      when Float64 then JSON::Any.new(value)
      when Bool    then JSON::Any.new(value)
      when String  then string_json_value(key, value)
      else              JSON::Any.new(value.to_s)
      end
    end

    private def string_json_value(key : String, value : String) : JSON::Any
      if key.ends_with?("_id") || key.ends_with?("_size")
        if parsed = value.to_i64?
          return JSON::Any.new(parsed)
        end
      end

      JSON::Any.new(value)
    end

    def request(id : String | Int32) : JSON::Any
      JSON.parse(auth_request("GET", "#{REQUESTS_PATH}/#{URI.encode_path_segment(id.to_s)}").body)
    end

    # `GET /api/requests/:id/print_specs`: the print specs selected for a print
    # request, or the product variant/product defaults.
    def request_print_specs(id : String | Int32, page : Int32 = 1, per_page : Int32 = 100) : Page
      list("#{REQUESTS_PATH}/#{URI.encode_path_segment(id.to_s)}/print_specs", page, per_page)
    end

    # `GET /api/fulfillment_requests`: one page of the account's fulfillment
    # requests, with the API's filters beside the page.
    def fulfillment_requests(
      page : Int32 = 1,
      per_page : Int32 = DEFAULT_PAGE_SIZE,
      filters : Hash(String, String) = {} of String => String,
    ) : Page
      list(FULFILLMENT_REQUESTS_PATH, page, per_page, filters)
    end

    def fulfillment_request(id : String | Int32) : JSON::Any
      JSON.parse(auth_request("GET", "#{FULFILLMENT_REQUESTS_PATH}/#{URI.encode_path_segment(id.to_s)}").body)
    end

    # `POST /api/fulfillment_requests`: creates a fulfillment request from a
    # request with its reserved quantity and optional print settings.
    def create_fulfillment_request(fields : Hash(String, _) = {} of String => String?) : JSON::Any
      create_record(FULFILLMENT_REQUESTS_PATH, fields)
    end

    def create_fulfillment_request(**fields) : JSON::Any
      hash = {} of String => String | Int32 | Int64 | Bool | Float64?
      fields.each { |name, value| hash[name.to_s] = value }
      create_fulfillment_request(hash)
    end

    # `PUT /api/fulfillment_requests/:id`: updates a fulfillment request,
    # sending only the given fields.
    def update_fulfillment_request(id : String | Int32, fields : Hash(String, _) = {} of String => String?) : JSON::Any
      update_record(FULFILLMENT_REQUESTS_PATH, id, fields)
    end

    def update_fulfillment_request(id : String | Int32, **fields) : JSON::Any
      hash = {} of String => String | Int32 | Int64 | Bool | Float64?
      fields.each { |name, value| hash[name.to_s] = value }
      update_fulfillment_request(id, hash)
    end

    # `POST /api/fulfillment_requests/:id/cancel`: cancels a fulfillment
    # request, optionally archiving it.
    def cancel_fulfillment_request(id : String | Int32, fields : Hash(String, _) = {} of String => String?) : JSON::Any
      endpoint = "#{FULFILLMENT_REQUESTS_PATH}/#{URI.encode_path_segment(id.to_s)}/cancel"
      JSON.parse(auth_request("POST", endpoint, json: json_payload(fields)).body)
    end

    def cancel_fulfillment_request(id : String | Int32, **fields) : JSON::Any
      hash = {} of String => String | Int32 | Int64 | Bool | Float64?
      fields.each { |name, value| hash[name.to_s] = value }
      cancel_fulfillment_request(id, hash)
    end

    # `PUT /api/fulfillment_requests/:id` with `archived: true`: archives one
    # of the account's fulfillment requests.
    def archive_fulfillment_request(id : String | Int32) : JSON::Any
      update_fulfillment_request(id, {"archived" => true})
    end

    # `POST /api/attachments`: uploads a local image or video as the
    # fulfillment request's quality check.
    def attach_fulfillment_request_image(id : String | Int32, path : String) : JSON::Any
      content_type = self.class.validate_attachment_file(path)
      attachment = upload_attachment("FulfillmentRequest", id, "quality_checks", path, content_type)
      invalidate_cache(FULFILLMENT_REQUESTS_PATH)
      attachment
    end

    # `POST /api/attachments`: uploads a local image as one of the fulfillment
    # report's images.
    def attach_fulfillment_report_image(id : String | Int32, path : String) : JSON::Any
      content_type = self.class.validate_attachment_file(path, images_only: true)
      attachment = upload_attachment("FulfillmentReport", id, "images", path, content_type)
      invalidate_cache(FULFILLMENT_REPORTS_PATH)
      invalidate_cache(FULFILLMENT_REQUESTS_PATH)
      attachment
    end

    private def upload_attachment(
      record_type : String,
      id : String | Int32,
      name : String,
      path : String,
      content_type : String,
    ) : JSON::Any
      io = IO::Memory.new
      builder = HTTP::FormData::Builder.new(io)
      builder.field("record_type", record_type)
      builder.field("record_id", id.to_s)
      builder.field("name", name)

      begin
        File.open(path, "rb") do |file|
          metadata = HTTP::FormData::FileMetadata.new(filename: File.basename(path))
          headers = HTTP::Headers{"Content-Type" => content_type}
          builder.file("file", file, metadata, headers)
        end
      rescue ex : File::Error
        raise Error.new("the file #{path} cannot be read: #{ex.message}")
      end
      builder.finish

      response = auth_request(
        "POST",
        ATTACHMENTS_PATH,
        raw_body: io.to_s,
        content_type: builder.content_type,
      )
      JSON.parse(response.body)
    end

    # `DELETE /api/attachments/:id`: removes one attachment.
    def delete_attachment(id : String | Int32) : JSON::Any
      response = auth_request("DELETE", "#{ATTACHMENTS_PATH}/#{URI.encode_path_segment(id.to_s)}")
      invalidate_cache(FULFILLMENT_REQUESTS_PATH)
      invalidate_cache(FULFILLMENT_REPORTS_PATH)
      JSON.parse(response.body)
    rescue JSON::ParseException
      JSON.parse(%({"success":true}))
    end

    # `GET /api/fulfillment_reports`: one page of the account's fulfillment
    # reports, with the API's filters beside the page.
    def fulfillment_reports(
      page : Int32 = 1,
      per_page : Int32 = DEFAULT_PAGE_SIZE,
      filters : Hash(String, String) = {} of String => String,
    ) : Page
      list(FULFILLMENT_REPORTS_PATH, page, per_page, filters)
    end

    def fulfillment_report(id : String | Int32) : JSON::Any
      JSON.parse(auth_request("GET", "#{FULFILLMENT_REPORTS_PATH}/#{URI.encode_path_segment(id.to_s)}").body)
    end

    # `POST /api/fulfillment_reports`: creates a fulfillment report for a
    # fulfillment request.
    def create_fulfillment_report(fields : Hash(String, _) = {} of String => String?) : JSON::Any
      report = create_record(FULFILLMENT_REPORTS_PATH, fields)
      invalidate_cache(FULFILLMENT_REQUESTS_PATH)
      report
    end

    def create_fulfillment_report(**fields) : JSON::Any
      hash = {} of String => String | Int32 | Int64 | Bool | Float64?
      fields.each { |name, value| hash[name.to_s] = value }
      create_fulfillment_report(hash)
    end

    # `PUT /api/fulfillment_reports/:id`: updates a fulfillment report,
    # sending only the given fields.
    def update_fulfillment_report(id : String | Int32, fields : Hash(String, _) = {} of String => String?) : JSON::Any
      report = update_record(FULFILLMENT_REPORTS_PATH, id, fields)
      invalidate_cache(FULFILLMENT_REQUESTS_PATH)
      report
    end

    def update_fulfillment_report(id : String | Int32, **fields) : JSON::Any
      hash = {} of String => String | Int32 | Int64 | Bool | Float64?
      fields.each { |name, value| hash[name.to_s] = value }
      update_fulfillment_report(id, hash)
    end

    # `GET /api/discussion_threads`: one page of threads for a discussable,
    # with `discussable_type`/`discussable_id` and any other filters.
    def discussion_threads(
      page : Int32 = 1,
      per_page : Int32 = DEFAULT_PAGE_SIZE,
      filters : Hash(String, String) = {} of String => String,
    ) : Page
      list(DISCUSSION_THREADS_PATH, page, per_page, filters)
    end

    def discussion_thread(id : String | Int32) : JSON::Any
      read_record(DISCUSSION_THREADS_PATH, id)
    end

    def create_discussion_thread(fields : Hash(String, _) = {} of String => String?) : JSON::Any
      create_record(DISCUSSION_THREADS_PATH, fields)
    end

    def update_discussion_thread(id : String | Int32, fields : Hash(String, _) = {} of String => String?) : JSON::Any
      update_record(DISCUSSION_THREADS_PATH, id, fields)
    end

    def delete_discussion_thread(id : String | Int32) : JSON::Any
      delete_record(DISCUSSION_THREADS_PATH, id)
    end

    def like_discussion_thread(id : String | Int32) : JSON::Any
      vote(DISCUSSION_THREADS_PATH, id, "like")
    end

    def dislike_discussion_thread(id : String | Int32) : JSON::Any
      vote(DISCUSSION_THREADS_PATH, id, "dislike")
    end

    # `GET /api/discussion_answers`: one page of answers to a thread.
    def discussion_answers(
      page : Int32 = 1,
      per_page : Int32 = DEFAULT_PAGE_SIZE,
      filters : Hash(String, String) = {} of String => String,
    ) : Page
      list(DISCUSSION_ANSWERS_PATH, page, per_page, filters)
    end

    def discussion_answer(id : String | Int32) : JSON::Any
      read_record(DISCUSSION_ANSWERS_PATH, id)
    end

    def create_discussion_answer(fields : Hash(String, _) = {} of String => String?) : JSON::Any
      create_record(DISCUSSION_ANSWERS_PATH, fields)
    end

    def update_discussion_answer(id : String | Int32, fields : Hash(String, _) = {} of String => String?) : JSON::Any
      update_record(DISCUSSION_ANSWERS_PATH, id, fields)
    end

    def delete_discussion_answer(id : String | Int32) : JSON::Any
      delete_record(DISCUSSION_ANSWERS_PATH, id)
    end

    def like_discussion_answer(id : String | Int32) : JSON::Any
      vote(DISCUSSION_ANSWERS_PATH, id, "like")
    end

    def dislike_discussion_answer(id : String | Int32) : JSON::Any
      vote(DISCUSSION_ANSWERS_PATH, id, "dislike")
    end

    # `GET /api/discussion_comments`: one page of comments or reviews for a
    # commentable, with `commentable_type`/`commentable_id` and other filters.
    def discussion_comments(
      page : Int32 = 1,
      per_page : Int32 = DEFAULT_PAGE_SIZE,
      filters : Hash(String, String) = {} of String => String,
    ) : Page
      list(DISCUSSION_COMMENTS_PATH, page, per_page, filters)
    end

    def discussion_comment(id : String | Int32) : JSON::Any
      read_record(DISCUSSION_COMMENTS_PATH, id)
    end

    def create_discussion_comment(fields : Hash(String, _) = {} of String => String?) : JSON::Any
      create_record(DISCUSSION_COMMENTS_PATH, fields)
    end

    def update_discussion_comment(id : String | Int32, fields : Hash(String, _) = {} of String => String?) : JSON::Any
      update_record(DISCUSSION_COMMENTS_PATH, id, fields)
    end

    def delete_discussion_comment(id : String | Int32) : JSON::Any
      delete_record(DISCUSSION_COMMENTS_PATH, id)
    end

    def like_discussion_comment(id : String | Int32) : JSON::Any
      vote(DISCUSSION_COMMENTS_PATH, id, "like")
    end

    def dislike_discussion_comment(id : String | Int32) : JSON::Any
      vote(DISCUSSION_COMMENTS_PATH, id, "dislike")
    end

    private def read_record(path : String, id : String | Int32) : JSON::Any
      JSON.parse(auth_request("GET", "#{path}/#{URI.encode_path_segment(id.to_s)}").body)
    end

    private def create_record(path : String, fields : Hash(String, _)) : JSON::Any
      JSON.parse(auth_request("POST", path, json: json_payload(fields)).body)
    end

    private def update_record(path : String, id : String | Int32, fields : Hash(String, _)) : JSON::Any
      JSON.parse(auth_request("PUT", "#{path}/#{URI.encode_path_segment(id.to_s)}", json: json_payload(fields)).body)
    end

    private def delete_record(path : String, id : String | Int32) : JSON::Any
      JSON.parse(auth_request("DELETE", "#{path}/#{URI.encode_path_segment(id.to_s)}").body)
    rescue JSON::ParseException
      JSON.parse(%({"success":true}))
    end

    private def vote(path : String, id : String | Int32, action : String) : JSON::Any
      endpoint = "#{path}/#{URI.encode_path_segment(id.to_s)}/#{action}"
      JSON.parse(auth_request("PUT", endpoint).body)
    rescue JSON::ParseException
      JSON.parse(%({"success":true}))
    end

    # `GET /api/my/notifications`: one page of the account's notifications.
    def notifications(page : Int32 = 1, per_page : Int32 = DEFAULT_PAGE_SIZE) : Page
      list(MY_NOTIFICATIONS_PATH, page, per_page)
    end

    # `GET /api/my/notifications/active`: one page of the unread notifications.
    def active_notifications(page : Int32 = 1, per_page : Int32 = DEFAULT_PAGE_SIZE) : Page
      list("#{MY_NOTIFICATIONS_PATH}/active", page, per_page)
    end

    # `GET /api/my/notifications/:id`.
    def notification(id : String | Int32) : JSON::Any
      JSON.parse(auth_request("GET", "#{MY_NOTIFICATIONS_PATH}/#{URI.encode_path_segment(id.to_s)}").body)
    end

    # `GET /api/my/user_notifications/:id`.
    def user_notification(id : String | Int32) : JSON::Any
      JSON.parse(auth_request("GET", "#{MY_USER_NOTIFICATIONS_PATH}/#{URI.encode_path_segment(id.to_s)}").body)
    end

    # `PATCH /api/my/user_notifications/:id`: marks one notification read.
    def read_user_notification(id : String | Int32) : JSON::Any
      body = {"status" => "read"}.to_json
      response = auth_request("PATCH", "#{MY_USER_NOTIFICATIONS_PATH}/#{URI.encode_path_segment(id.to_s)}", json: body)
      JSON.parse(response.body)
    end

    # `POST /api/my/user_notifications/:id/respond`: answers a poll.
    def respond_user_notification(id : String | Int32, selected_options : Array(Int32)) : JSON::Any
      body = {"selected_options" => selected_options}.to_json
      response = auth_request("POST", "#{MY_USER_NOTIFICATIONS_PATH}/#{URI.encode_path_segment(id.to_s)}/respond", json: body)
      JSON.parse(response.body)
    end

    # `GET /api/my/settings/notifications`: every topic's channels.
    def notification_settings : Array(JSON::Any)
      body = auth_request("GET", MY_NOTIFICATION_SETTINGS_PATH).body
      json = JSON.parse(body)
      settings = json.as_a? || json.as_h?.try(&.["results"]?.try(&.as_a?))

      settings || raise Error.new("the API returned no notification settings")
    rescue JSON::ParseException
      raise Error.new("the API returned no notification settings")
    end

    # `GET /api/my/settings/notifications/:topic`.
    def notification_setting(topic : String) : JSON::Any
      JSON.parse(auth_request("GET", "#{MY_NOTIFICATION_SETTINGS_PATH}/#{URI.encode_path_segment(topic)}").body)
    end

    # `PUT /api/my/settings/notifications/:topic`: changes only the channels
    # given, leaving the others as they are.
    def update_notification_setting(
      topic : String,
      email : Bool? = nil,
      telegram : Bool? = nil,
      in_app : Bool? = nil,
    ) : JSON::Any
      fields = {} of String => Bool
      unless email.nil?
        fields["email"] = email
      end
      unless telegram.nil?
        fields["telegram"] = telegram
      end
      unless in_app.nil?
        fields["in_app"] = in_app
      end

      response = auth_request("PUT", "#{MY_NOTIFICATION_SETTINGS_PATH}/#{URI.encode_path_segment(topic)}", json: fields.to_json)
      JSON.parse(response.body)
    end

    # Sends an authenticated request, refreshing once when the token expired or
    # the API refuses it.
    #
    # A GET goes through the HTTP cache when the client has one. *cacheable*
    # marks reference data that may use the configured lifetime when the
    # response names none; *refresh* skips the lookup but stores the answer.
    def auth_request(
      method : String,
      endpoint : String,
      params : Hash(String, String)? = nil,
      form : Hash(String, String)? = nil,
      json : String? = nil,
      cacheable : Bool = false,
      refresh : Bool = false,
      raw_body : String? = nil,
      content_type : String? = nil,
    ) : HTTP::Client::Response
      refresh_if_expired
      token = @session.access_token!

      begin
        exec(
          method,
          endpoint,
          params: params,
          form: form,
          json: json,
          authorization: "Bearer #{token}",
          cacheable: cacheable,
          refresh: refresh,
          raw_body: raw_body,
          content_type: content_type,
        )
      rescue ex : UnauthorizedError
        raise ex unless refresh_on_unauthorized?

        refresh!
        exec(
          method,
          endpoint,
          params: params,
          form: form,
          json: json,
          authorization: "Bearer #{@session.access_token!}",
          cacheable: cacheable,
          refresh: refresh,
          raw_body: raw_body,
          content_type: content_type,
        )
      end
    end

    # Whether a `401` can be about expiry: only for a token we already believe is
    # expired, or one whose expiry we never learned. A token that is still good
    # was refused for another reason — a missing scope or role — and refreshing
    # would spend the refresh token on nothing.
    private def refresh_on_unauthorized? : Bool
      return false unless @session.refreshable?

      expiry = @session.expires_at
      expiry.nil? || @session.expired?
    end

    private def refresh_if_expired : Nil
      # A session with a refresh token but no access token is refreshed too:
      # the access token may be the part that was lost, not the whole session.
      return unless @session.expired? || (@session.access_token.nil? && @session.refreshable?)

      if @session.refreshable?
        refresh!
      else
        raise MissingCredentialError.new("the session expired: run 'drarctl auth login'")
      end
    end

    private def list(
      path : String,
      page : Int32,
      per_page : Int32,
      filters : Hash(String, String) = {} of String => String,
    ) : Page
      params = {"page" => page.to_s, "per_page" => per_page.to_s}
      filters.each do |name, value|
        # The page arguments are the caller's, never a filter's.
        next if name == "page" || name == "per_page"

        params[name] = value
      end

      response = auth_request("GET", path, params: params)
      Page.parse(response.body, page, per_page)
    end

    private def token_request(form : Hash(String, String)) : Tokens
      response = raw_exec("POST", TOKEN_PATH, form: form)

      # A server failure is not a refusal: the request may have spent the
      # refresh token, so it is classified as an uncertain delivery whatever
      # the body says.
      if response.status.server_error?
        raise(Error.from_response(response) || Error.new("the token endpoint failed"))
      end

      begin
        json = JSON.parse(response.body)
      rescue JSON::ParseException
        raise(Error.from_response(response) || Error.new("the token endpoint answered with no JSON"))
      end

      if code = nested_string(json["error"]?, "code") || json["error"]?.try(&.as_s?)
        description = json["error_description"]?.try(&.as_s?) || nested_string(json["error"]?, "message")
        raise OAuthError.new(code, description)
      end
      if error = Error.from_response(response)
        raise error
      end

      Tokens.from_json(json)
    end

    private def exec(
      method : String,
      endpoint : String,
      params : Hash(String, String)? = nil,
      form : Hash(String, String)? = nil,
      json : String? = nil,
      authorization : String? = nil,
      cacheable : Bool = false,
      refresh : Bool = false,
      raw_body : String? = nil,
      content_type : String? = nil,
    ) : HTTP::Client::Response
      if method.upcase == "GET" && (cache = @cache)
        return cached_exec(cache, method, endpoint, params, form, json, authorization, cacheable, refresh)
      end

      response = raw_exec(
        method,
        endpoint,
        params: params,
        form: form,
        json: json,
        authorization: authorization,
        raw_body: raw_body,
        content_type: content_type,
      )
      error = Error.from_response(response)
      raise error if error

      invalidate_after(method, endpoint) unless method.upcase == "GET"
      response
    end

    # A GET through the HTTP cache: reuse a fresh entry, revalidate a stale one
    # with its validator, and store what the headers allow.
    private def cached_exec(
      cache : Cache,
      method : String,
      endpoint : String,
      params : Hash(String, String)?,
      form : Hash(String, String)?,
      json : String?,
      authorization : String?,
      cacheable : Bool,
      refresh : Bool,
    ) : HTTP::Client::Response
      http_cache = HTTPCache.new(cache)
      key = http_cache_key(method, endpoint, params, authorization)
      file = cache.path(key)
      now = Time.utc
      entry = refresh ? nil : http_cache.lookup(key)

      if entry
        if entry.fresh?(now)
          Log.trace { "Cache hit key=#{key} file=#{file}" }
          return entry.to_response
        end
        if entry.validator
          Log.trace { "Cache revalidate key=#{key} file=#{file}" }
        else
          Log.trace { "Cache miss key=#{key} file=#{file}" }
        end
      else
        Log.trace { "Cache miss key=#{key} file=#{file}" }
      end

      etag = entry.try(&.etag)
      modified = entry.try(&.last_modified)
      response = raw_exec(
        method,
        endpoint,
        params: params,
        form: form,
        json: json,
        authorization: authorization,
        if_none_match: etag,
        if_modified_since: etag ? nil : modified,
      )

      if response.status.not_modified? && entry
        return http_cache.revalidate(key, entry, response, now, cacheable ? cache.ttl : nil).to_response
      end

      error = Error.from_response(response)
      raise error if error

      http_cache.store(key, response, now, cacheable ? cache.ttl : nil)
      response
    end

    # The key of one request: method, normalized URL, sorted query and the
    # credential scope, so two accounts never share an answer.
    private def http_cache_key(
      method : String,
      endpoint : String,
      params : Hash(String, String)?,
      authorization : String?,
    ) : String
      path = "#{@base_path}#{endpoint}"
      if params && !params.empty?
        sorted = Hash(String, String).new
        params.keys.sort!.each { |name| sorted[name] = params[name] }
        path = "#{path}?#{URI::Params.encode(sorted)}"
      end

      key = "#{method.upcase} #{request_url(path)}"
      if authorization
        key = "#{key} auth=#{Digest::SHA256.hexdigest(authorization)[0, 16]}"
      end
      key
    end

    # Drops cached answers for the resource a successful mutation touched.
    private def invalidate_after(method : String, endpoint : String) : Nil
      return if method.upcase == "GET"

      invalidate_cache(resource_path(endpoint))
    end

    # Removes every GET entry under *path* and traces what it removed.
    private def invalidate_cache(path : String) : Nil
      cache = @cache
      return unless cache

      prefix = "GET #{request_url("#{@base_path}#{path}")}"
      removed = HTTPCache.new(cache).invalidate(prefix)
      if file = removed.first?
        Log.trace { "Cache invalidate path=#{path} file=#{file} removed=#{removed.size}" }
      else
        Log.trace { "Cache invalidate path=#{path} removed=0" }
      end
    end

    # The resource a path belongs to: `/api/printers/models/1` is printers,
    # and the account's own records keep their `/api/my/<name>` root.
    private def resource_path(endpoint : String) : String
      segments = endpoint.split('/').reject(&.empty?)
      depth = segments[1]? == "my" ? 3 : 2
      "/#{segments.first(depth).join('/')}"
    end

    private def raw_exec(
      method : String,
      endpoint : String,
      params : Hash(String, String)? = nil,
      form : Hash(String, String)? = nil,
      json : String? = nil,
      authorization : String? = nil,
      if_none_match : String? = nil,
      if_modified_since : String? = nil,
      raw_body : String? = nil,
      content_type : String? = nil,
    ) : HTTP::Client::Response
      headers = HTTP::Headers.new
      headers["Accept"] = "application/json"
      headers["User-Agent"] = @user_agent
      headers["Connection"] = "Keep-Alive"
      headers["Authorization"] = authorization if authorization
      headers["If-None-Match"] = if_none_match if if_none_match
      headers["If-Modified-Since"] = if_modified_since if if_modified_since

      body = nil
      if raw_body
        headers["Content-Type"] = content_type if content_type
        body = raw_body
      elsif form
        headers["Content-Type"] = "application/x-www-form-urlencoded"
        body = URI::Params.encode(form)
      elsif json
        headers["Content-Type"] = "application/json"
        body = json
      end

      path = request_path(endpoint, params)
      response = begin
        http.exec(method.upcase, path, headers: headers, body: body)
      rescue ex : IO::Error | OpenSSL::SSL::Error
        raise NetworkError.new("could not reach #{@host}: #{ex.message}", cause: ex)
      end
      trace_body = body
      if raw_body && content_type.try(&.starts_with?("multipart/")) && body
        trace_body = "[multipart body: #{body.bytesize} bytes]"
      end
      trace method, path, headers, trace_body, response

      response
    end

    private def nested_string(value : JSON::Any?, key : String) : String?
      value.try(&.as_h?).try(&.[key]?).try(&.as_s?)
    end

    private def request_path(endpoint : String, params : Hash(String, String)?) : String
      path = "#{@base_path}#{endpoint}"
      return path if params.nil? || params.empty?

      "#{path}?#{URI::Params.encode(params)}"
    end

    # Field names whose values are credentials, never traced.
    SENSITIVE_FIELDS = Set{
      "access_token", "refresh_token", "device_code", "id_token",
      "client_secret", "token",
    }

    private def trace(
      method : String,
      path : String,
      headers : HTTP::Headers,
      body : String?,
      response : HTTP::Client::Response,
    ) : Nil
      # The credential values this exchange carries, masked wherever they
      # appear: a field name is not the only place a token can show up.
      secrets = trace_secrets(headers, body)
      Log.trace do
        "Request method=#{method.upcase} url=#{request_url(path)} " \
        "headers=#{masked(trace_headers(headers), secrets)} " \
        "body=#{one_line(masked(redacted_body(body, headers["Content-Type"]?), secrets))}"
      end
      Log.trace do
        "Response status=#{response.status_code} #{response.status_message} " \
        "headers=#{masked(trace_headers(response.headers), secrets)} " \
        "body=#{one_line(masked(redacted_json(response.body), secrets))}"
      end
    end

    # The credential values a trace must never show, whatever field or text
    # they appear in: the authorization credential and every sensitive form
    # value.
    private def trace_secrets(headers : HTTP::Headers, body : String?) : Array(String)
      secrets = [] of String

      if authorization = headers["Authorization"]?
        _scheme, _space, credential = authorization.partition(' ')
        secrets << credential unless credential.empty?
      end

      if body && headers["Content-Type"]?.try(&.starts_with?("application/x-www-form-urlencoded"))
        begin
          URI::Params.parse(body).each do |name, value|
            secrets << value if sensitive?(name) && !value.empty?
          end
        rescue ArgumentError
          # A body that is not a form carries no field to mask by name.
        end
      end

      # Longest first, so a token that contains another is masked whole.
      secrets.uniq!.sort! { |left, right| right.size <=> left.size }
    end

    # *text* with every secret replaced by `[REDACTED]`.
    private def masked(text : String, secrets : Array(String)) : String
      secrets.each { |secret| text = text.gsub(secret, "[REDACTED]") }
      text
    end

    # The headers as one line, with every credential value replaced by
    # `[REDACTED]`; an Authorization scheme such as `Bearer` stays readable.
    private def trace_headers(headers : HTTP::Headers) : String
      redacted = HTTP::Headers.new
      headers.each do |name, values|
        values.each { |value| redacted.add(name, redacted_header(name, value)) }
      end
      one_line(redacted.to_s)
    end

    private def redacted_header(name : String, value : String) : String
      return value unless SENSITIVE_HEADERS.includes?(name.downcase)
      # Only Authorization keeps a readable scheme; every other credential
      # header is replaced whole.
      return "[REDACTED]" unless name.downcase == "authorization"

      scheme, _, rest = value.partition(' ')
      return "[REDACTED]" if rest.empty?
      return "#{scheme} [REDACTED]" if %w[bearer basic].includes?(scheme.downcase)

      "[REDACTED]"
    end

    private def redacted_body(body : String?, content_type : String?) : String
      return "" unless body

      if content_type.try(&.starts_with?("application/x-www-form-urlencoded"))
        redact_form(body)
      elsif content_type.try(&.starts_with?("application/json"))
        redacted_json(body)
      else
        body
      end
    end

    private def redact_form(body : String) : String
      pairs = URI::Params.parse(body).map do |name, value|
        {name, sensitive?(name) ? "[REDACTED]" : value}
      end

      URI::Params.encode(pairs.to_h)
    rescue ArgumentError
      "[REDACTED]"
    end

    # JSON with every credential field replaced, or the text unchanged when it
    # is not JSON.
    private def redacted_json(body : String) : String
      value = JSON.parse(body)
      io = IO::Memory.new
      JSON.build(io) { |builder| redacted_json(value, builder) }
      io.to_s
    rescue JSON::ParseException
      body
    end

    private def redacted_json(value : JSON::Any, builder : JSON::Builder) : Nil
      case raw = value.raw
      when Hash
        builder.object do
          raw.each do |name, item|
            builder.field name do
              if sensitive?(name)
                builder.string "[REDACTED]"
              else
                redacted_json(item, builder)
              end
            end
          end
        end
      when Array
        builder.array do
          raw.each { |item| redacted_json(item, builder) }
        end
      else
        value.to_json(builder)
      end
    end

    private def sensitive?(name : String) : Bool
      SENSITIVE_FIELDS.includes?(name.downcase)
    end

    private def one_line(value : String) : String
      value.gsub('\n', "\\n").gsub('\r', "\\r")
    end

    private def request_url(path : String) : String
      scheme = @tls ? "https" : "http"
      default_port = @tls ? 443 : 80
      port = @port == default_port ? "" : ":#{@port}"

      "#{scheme}://#{@host}#{port}#{path}"
    end

    private def http : HTTP::Client
      @http ||= begin
        client = HTTP::Client.new(@host, @port, tls: tls_context)
        client.connect_timeout = CONNECT_TIMEOUT
        client.read_timeout = READ_TIMEOUT
        client
      end
    end

    private def tls_context : OpenSSL::SSL::Context::Client | Bool
      return @tls unless @tls && @insecure

      context = OpenSSL::SSL::Context::Client.new
      context.verify_mode = OpenSSL::SSL::VerifyMode::NONE
      context
    end
  end
end
