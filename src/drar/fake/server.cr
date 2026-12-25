require "big"
require "http/formdata"
require "http/server"
require "json"
require "mime/multipart"
require "socket"
require "time"
require "uri"

require "../client"

module Drar
  module Fake
    # One call the fake server answered.
    struct Call
      getter method : String
      getter path : String
      getter query : String?
      getter headers : HTTP::Headers
      getter body : String?

      def initialize(@method : String, @path : String, @query : String? = nil, @headers : HTTP::Headers = HTTP::Headers.new, @body : String? = nil)
      end

      # The form body, parsed.
      def form : URI::Params
        URI::Params.parse(@body || "")
      end
    end

    # A stand-in for the DrukArmy API, served from the test process.
    #
    # It binds an ephemeral port on the loopback interface, answers the OAuth
    # device flow and the read endpoints, and keeps its state in memory. Tests
    # need no network and no real credentials.
    class Server
      DEVICE_CODE = "fake-device-code"
      USER_CODE   = "ABCD-EFGH"
      CLIENT_ID   = "fake-client-id"

      getter access_token : String
      property refresh_token : String
      getter calls : Array(Call) = Array(Call).new

      # How many polls answer `authorization_pending` before the flow is
      # approved. Zero means the first poll succeeds.
      property pending_polls : Int32 = 0

      # How many polls answer `slow_down`, after which one poll succeeds.
      property slow_down_polls : Int32 = 0

      # Whether the next poll is denied by the user.
      property? deny : Bool = false

      # Whether the sign-in code has expired.
      property? expired : Bool = false

      # The interval the device-code response asks the client to wait.
      property interval : Int32 = 0

      # Whether the device-code response should carry scheme-less verification
      # URIs, so callers can exercise HTTPS normalization.
      property? schemeless_verification_uri : Bool = false
      property? schemeless : Bool = false
      property? verification_uri_schemeless : Bool = false
      property? scheme_less : Bool = false

      # Optional overrides for the device-code verification URIs.
      property verification_uri : String? = nil
      property verification_uri_complete : String? = nil

      # An API path prefix, such as `/v2`, that routing strips while the
      # recorded call keeps the full path.
      property path_prefix : String = ""

      # Extra headers every answer carries, for cache tests.
      property response_headers : HTTP::Headers = HTTP::Headers.new

      # Extra headers for the answers to one request path, merged over
      # `response_headers`.
      getter path_headers : Hash(String, HTTP::Headers) = Hash(String, HTTP::Headers).new

      # The ETag of one request path. A request whose `If-None-Match` matches
      # it is answered `304 Not Modified`.
      getter etags : Hash(String, String) = Hash(String, String).new

      # A forced failure for one request path: the status and body to answer
      # with instead of the endpoint's own answer.
      getter path_failures : Hash(String, Tuple(HTTP::Status, String)) = Hash(String, Tuple(HTTP::Status, String)).new

      # Makes the token endpoint answer *token_failure* with *token_failure_body*
      # instead of a token, for the failure paths.
      property token_failure : HTTP::Status? = nil
      property token_failure_body : String = ""

      getter request_records : Array(JSON::Any)
      getter request_print_spec_records : Hash(String, Array(JSON::Any))
      getter printer_records : Array(JSON::Any)
      getter printer_model_records : Array(JSON::Any)
      getter printer_manufacturer_records : Array(JSON::Any)
      getter fulfillment_request_records : Array(JSON::Any)
      getter fulfillment_report_records : Array(JSON::Any)
      getter attachment_records : Array(JSON::Any)
      getter discussion_thread_records : Array(JSON::Any)
      getter discussion_answer_records : Array(JSON::Any)
      getter discussion_comment_records : Array(JSON::Any)
      getter notification_records : Array(JSON::Any)
      getter user_notification_records : Array(JSON::Any)
      getter notification_setting_records : Array(JSON::Any)

      @server : HTTP::Server
      @address : Socket::IPAddress?

      def initialize
        @access_token = "fake-access-token"
        @refresh_token = "fake-refresh-token"
        @request_records = [
          JSON.parse(%({"id": 1, "type": "print", "state": "confirmed", "quantity": 10, "product": {"name_uk": "Tourniquet"}, "product_print_specs": [{"id": 101, "name_uk": "Tourniquet", "quantity": 4}, {"id": 102, "name_en": "Patch", "quantity": 6}], "created_at": "2026-11-30T10:00:00Z"})),
          JSON.parse(%q({"id": 2, "type": "print", "state": "reserved", "quantity": 5, "product": {"name_uk": "Patch", "contacts_for_pressman": "<div class=\"trix-content\">\n  <div>Telegram: @megazvezd</div>\n</div>\n", "curator_contacts": ["0979049727"]}, "contact": "tg:@volnov", "curators_contact_info": [{"nickname": "Вольнов", "telegram": "volnov", "whatsapp_pressmen": "+380 93 933 5924", "signal_pressman": "drukarmy.01", "avatar_url": "https://www.gravatar.com/avatar/e3eae15a6e566fcf1f954da9eaa2acf40f0efa69a18ef497dce69b3fcefec90f?d=mp&r=g&s=50"}, {"nickname": "Axon", "telegram": "hmbvb", "whatsapp_pressmen": "+38 093 494 43 62", "signal_pressman": "", "avatar_url": "https://www.gravatar.com/avatar/cdca9c28c426877a4c0d158f011996528949c385e9c7a620faaee2722d4802d4?d=mp&r=g&s=50"}], "created_at": "2026-11-30T11:00:00Z"})),
        ]
        @request_print_spec_records = Hash(String, Array(JSON::Any)).new
        @printer_manufacturer_records = [
          JSON.parse(%({"id": 1, "name": "Prusa"})),
          JSON.parse(%({"id": 2, "name": "Elegoo"})),
        ]
        @printer_model_records = [
          JSON.parse(%({"id": 10, "name": "MK4", "printer_type": "FDM", "x_size": 250, "y_size": 210, "z_size": 220, "printer_manufacturer_id": 1, "printer_manufacturer": {"id": 1, "name": "Prusa"}, "filament_size_id": 1, "filament_size": {"id": 1, "name": "1.75"}})),
        ]
        @printer_records = [
          JSON.parse(%({"id": 7, "name": "Prusa MK4", "custom_name": "Workshop", "x_size": 250, "y_size": 210, "z_size": 220, "printer_type": 0, "status": "working", "moderation_state": "not_required", "image_url": null, "printer_model_id": 3, "printer_model": {"id": 3, "name": "MK4"}, "printer_manufacturer": {"id": 1, "name": "Prusa"}, "filament_size": {"id": 1, "name": "1.75"}})),
          JSON.parse(%({"id": 9, "name": "Elegoo Mars", "custom_name": "", "x_size": 120, "y_size": 68, "z_size": 150, "printer_type": 1, "status": "maintenance", "moderation_state": "pending", "image_url": null, "printer_model_id": null, "printer_model": {}, "printer_manufacturer": {}, "filament_size": {}})),
        ]
        @fulfillment_request_records = [
          JSON.parse(%({"id": 10, "state": "approved", "request": {"id": 1, "product": {"name_uk": "Tourniquet"}, "product_variant": {"sku": "MEGA", "slug": "Standard", "options": [{"variant": "Type", "variant_uk": "Тип", "variant_en": "Type", "value": "Standard", "value_uk": "Стандарт", "value_en": "Standard"}]}}, "quality_check_passed": true, "reserved": 4, "printed": 2, "shipped": 1, "created_at": "2026-11-30T10:00:00Z", "updated_at": "2026-11-30T10:00:00Z"})),
        ]
        @fulfillment_report_records = [
          JSON.parse(%({"id": 20, "request": {"id": 1}, "fulfillment_request": {"id": 10}, "quantity_sent": 2, "ttn": "20450000000000", "shipping_method": "np", "created_at": "2026-11-30T12:00:00Z"})),
        ]
        @attachment_records = [] of JSON::Any
        @discussion_thread_records = [
          JSON.parse(%({"id": 301, "title": "Layer shifting", "content": "The layers shift on tall prints.", "discussable_type": "Product", "discussable_id": 1, "answers_count": 1, "comments_count": 2, "likes_count": 3, "dislikes_count": 0, "created_at": "2026-01-10T10:00:00Z", "updated_at": "2026-01-10T10:00:00Z", "author": {"nickname": "maker-one", "rating": 4.5}})),
          JSON.parse(%({"id": 302, "title": "Nozzle clog", "content": "The nozzle clogs after an hour.", "discussable_type": "Printer", "discussable_id": 7, "answers_count": 0, "comments_count": 1, "likes_count": 1, "dislikes_count": 2, "created_at": "2026-01-11T11:00:00Z", "updated_at": "2026-01-11T11:00:00Z", "author": {"nickname": "maker-two", "rating": 3.0}})),
        ]
        @discussion_answer_records = [
          JSON.parse(%({"id": 401, "discussion_thread_id": 301, "content": "Tighten the belts.", "correct": true, "comments_count": 0, "likes_count": 2, "dislikes_count": 0, "created_at": "2026-01-10T12:00:00Z", "updated_at": "2026-01-10T12:00:00Z", "author": {"nickname": "maker-one"}})),
        ]
        @discussion_comment_records = [
          JSON.parse(%({"id": 501, "commentable_type": "DiscussionThread", "commentable_id": 301, "content": "Same here.", "rating": 5, "pros": "Fast", "cons": "None", "pinned": false, "public": true, "likes_count": 4, "dislikes_count": 1, "created_at": "2026-01-10T13:00:00Z", "updated_at": "2026-01-10T13:00:00Z", "author": {"nickname": "maker-two"}, "replies": []})),
        ]
        @notification_records = [
          JSON.parse(%({"user_notification_id": 42, "notification_id": 1, "notification_type": "poll", "status": "unread", "title_uk": "Оновлення", "title_en": "Update", "snooze_until": null, "created_at": "2026-12-01T10:00:00Z"})),
        ]
        @user_notification_records = [
          JSON.parse(%({"id": 42, "notification_id": 1, "status": "unread", "notification": {"id": 1, "type": "poll", "title_uk": "Оновлення", "title_en": "Update"}, "options": [{"id": 1, "title": "Yes"}, {"id": 3, "title": "No"}], "snooze_until": null, "created_at": "2026-12-01T10:00:00Z"})),
        ]
        @notification_setting_records = [
          JSON.parse(%({"topic": "requests", "email": true, "telegram": false, "in_app": true})),
        ]
        @server = HTTP::Server.new { |context| handle(context) }
      end

      # Serves for the duration of the block, closing after it.
      def self.run(&)
        server = new
        server.start

        begin
          yield server
        ensure
          server.close
        end
      end

      def start : Socket::IPAddress
        @address ||= begin
          bound = @server.bind_tcp("127.0.0.1", 0)
          spawn { @server.listen unless @server.closed? }
          bound
        end
      end

      def address : Socket::IPAddress
        start
      end

      def close : Nil
        @server.close unless @server.closed?
      end

      # The base URL a client can be pointed at.
      def api_url : String
        "http://#{address.address}:#{address.port}"
      end

      # A client pointed at this server, holding the current access token.
      def client(session : Session? = nil) : Client
        tokens = session || Session.new(access_token: access_token)
        Client.new(api_url, tokens)
      end

      # Makes the current access token stale and returns the new one, so a
      # client with a refresh token has to refresh.
      def rotate_access_token! : String
        @access_token = "#{@access_token}-next"
      end

      private def handle(context : HTTP::Server::Context) : Nil
        request = context.request
        body = request.body.try(&.gets_to_end)
        calls << Call.new(request.method, request.path, request.query, request.headers, body)
        context.response.content_type = "application/json"
        copy_headers(context.response.headers, response_headers)
        path_headers[request.path]?.try { |headers| copy_headers(context.response.headers, headers) }

        if failure = path_failures[request.path]?
          context.response.status = failure[0]
          context.response.print(failure[1])
          return
        end

        return if not_modified(context, request)

        strip_path_prefix(request)
        route context, request, body
      end

      # Removes the optional API path prefix before routing, so a client
      # pointed at `.../v2` still reaches the same endpoints. The call is
      # recorded with the full path.
      private def strip_path_prefix(request : HTTP::Request) : Nil
        prefix = path_prefix
        return if prefix.empty?

        path = request.path
        return unless path == prefix || path.starts_with?("#{prefix}/")

        stripped = path[prefix.size..]?
        request.path = stripped.nil? || stripped.empty? ? "/" : stripped
      end

      # Adds every header of *source* to *target*.
      private def copy_headers(target : HTTP::Headers, source : HTTP::Headers) : Nil
        source.each do |name, values|
          values.each { |value| target.add(name, value) }
        end
      end

      # Answers a conditional request whose ETag still matches, and otherwise
      # sends the path's current ETag. Says whether the request was answered.
      private def not_modified(context : HTTP::Server::Context, request : HTTP::Request) : Bool
        etag = etags[request.path]?
        return false unless etag

        context.response.headers["ETag"] = etag
        return false unless request.headers["If-None-Match"]? == etag

        context.response.status = HTTP::Status::NOT_MODIFIED
        true
      end

      private def route(context : HTTP::Server::Context, request : HTTP::Request, body : String?) : Nil
        path = request.path

        case {request.method, path}
        when {"POST", Client::DEVICE_CODE_PATH}
          device_code context
        when {"POST", Client::TOKEN_PATH}
          token context, body
        when {"POST", Client::REVOKE_PATH}
          context.response.print({success: true}.to_json)
        else
          authorized(context, request) { authorized_route(context, request, body) }
        end
      end

      # Dispatches an authenticated call by its method.
      private def authorized_route(context : HTTP::Server::Context, request : HTTP::Request, body : String?) : Nil
        path = request.path

        case request.method
        when "GET"
          read context, request
        when "POST"
          post_route context, request, body
        when "PATCH"
          patch_route context, path, body
        when "PUT"
          put_route context, path, body
        when "DELETE"
          delete_route context, path
        else
          error context, HTTP::Status::NOT_FOUND, "unknown endpoint"
        end
      end

      private def post_route(context : HTTP::Server::Context, request : HTTP::Request, body : String?) : Nil
        path = request.path

        if path == Client::USER_PRINTERS_PATH
          create_printer context, body
        elsif path == Client::FULFILLMENT_REQUESTS_PATH
          create_fulfillment_request context, body
        elsif path.starts_with?("#{Client::FULFILLMENT_REQUESTS_PATH}/") && path.ends_with?("/cancel")
          cancel_fulfillment_request context, path, body
        elsif path == Client::FULFILLMENT_REPORTS_PATH
          create_fulfillment_report context, body
        elsif path == Client::ATTACHMENTS_PATH
          create_attachment context, request, body
        elsif path.starts_with?("#{Client::MY_USER_NOTIFICATIONS_PATH}/") && path.ends_with?("/respond")
          respond_user_notification context, path, body
        elsif discussion_base(path)
          discussion_create context, path, body
        else
          error context, HTTP::Status::NOT_FOUND, "unknown endpoint"
        end
      end

      private def patch_route(context : HTTP::Server::Context, path : String, body : String?) : Nil
        if path.starts_with?("#{Client::MY_USER_NOTIFICATIONS_PATH}/")
          update_user_notification context, path, body
        else
          error context, HTTP::Status::NOT_FOUND, "unknown endpoint"
        end
      end

      private def put_route(context : HTTP::Server::Context, path : String, body : String?) : Nil
        if path.starts_with?("#{Client::USER_PRINTERS_PATH}/status/")
          printer_status context, path, body
        elsif discussion_vote?(path)
          discussion_vote context, path
        elsif discussion_base(path)
          discussion_update context, path, body
        elsif path.starts_with?("#{Client::FULFILLMENT_REQUESTS_PATH}/")
          update_fulfillment_request context, path, body
        elsif path.starts_with?("#{Client::FULFILLMENT_REPORTS_PATH}/")
          update_fulfillment_report context, path, body
        elsif path.starts_with?("#{Client::USER_PRINTERS_PATH}/")
          update_printer context, path, body
        elsif path.starts_with?("#{Client::MY_NOTIFICATION_SETTINGS_PATH}/")
          update_notification_setting context, path, body
        else
          error context, HTTP::Status::NOT_FOUND, "unknown endpoint"
        end
      end

      private def delete_route(context : HTTP::Server::Context, path : String) : Nil
        if discussion_base(path)
          discussion_delete context, path
        elsif path.starts_with?("#{Client::ATTACHMENTS_PATH}/")
          delete_attachment context, path
        elsif path.starts_with?("#{Client::USER_PRINTERS_PATH}/")
          delete_printer context, path
        else
          error context, HTTP::Status::NOT_FOUND, "unknown endpoint"
        end
      end

      private def authorized(context : HTTP::Server::Context, request : HTTP::Request, &) : Nil
        unless request.headers["Authorization"]? == "Bearer #{access_token}"
          return error context, HTTP::Status::UNAUTHORIZED, "unauthorized"
        end

        yield
      end

      private def read(context : HTTP::Server::Context, request : HTTP::Request) : Nil
        path = request.path

        if base = discussion_base(path)
          prefix, records, _fields = base
          return path == prefix ? discussion_list(context, request, records) : find(context, path, prefix, records)
        end

        if path == Client::ME_PATH
          me context
        elsif path == Client::REQUESTS_PATH
          list context, request, request_records
        elsif path.ends_with?("/print_specs") && path.starts_with?("#{Client::REQUESTS_PATH}/")
          request_print_specs context, path
        elsif read_my_notifications context, request, path
          nil
        else
          read_catalog context, request, path
        end
      end

      # Answers the `/api/my` notification reads, and says whether *path* was one.
      private def read_my_notifications(context : HTTP::Server::Context, request : HTTP::Request, path : String) : Bool
        if path == "#{Client::MY_NOTIFICATIONS_PATH}/active"
          list context, request, active_notification_records
        elsif path == Client::MY_NOTIFICATIONS_PATH
          list context, request, notification_records
        elsif path.starts_with?("#{Client::MY_NOTIFICATIONS_PATH}/")
          find_any context, path, Client::MY_NOTIFICATIONS_PATH, notification_records
        elsif path == Client::MY_NOTIFICATION_SETTINGS_PATH
          context.response.print(notification_setting_records.to_json)
        elsif path.starts_with?("#{Client::MY_NOTIFICATION_SETTINGS_PATH}/")
          find_topic context, path, notification_setting_records
        elsif path.starts_with?("#{Client::MY_USER_NOTIFICATIONS_PATH}/")
          find context, path, Client::MY_USER_NOTIFICATIONS_PATH, user_notification_records
        else
          return false
        end

        true
      end

      # The notifications still waiting for an answer.
      private def active_notification_records : Array(JSON::Any)
        notification_records.select { |record| record["status"]?.try(&.as_s?) == "unread" }
      end

      private def me(context : HTTP::Server::Context) : Nil
        context.response.print({
          "user_id"       => 1,
          "connection_id" => 2,
          "client_id"     => CLIENT_ID,
          "scope"         => "user read:requests",
          "expires_at"    => "2026-11-30T23:00:00Z",
        }.to_json)
      end

      private def read_catalog(context : HTTP::Server::Context, request : HTTP::Request, path : String) : Nil
        if path == Client::PRINTER_MODELS_PATH
          printer_models context, request
        elsif path.starts_with?("#{Client::PRINTER_MANUFACTURERS_PATH}/") && path.ends_with?("/models")
          context.response.print(printer_model_records.to_json)
        elsif path == Client::PRINTER_MANUFACTURERS_PATH
          context.response.print(printer_manufacturer_records.to_json)
        elsif path == Client::USER_PRINTERS_PATH
          list context, request, sorted_printer_records(request)
        else
          read_account context, request, path
        end
      end

      # The sortable columns of `GET /api/printers/models`.
      PRINTER_MODEL_SORTABLE_FIELDS = %w[
        id name printer_manufacturer_id printer_type x_size y_size z_size
        filament_size_id discussion_comments_count created_at updated_at
        legacy_image_url
      ]

      # The printer type ids the list endpoints understand, by name.
      PRINTER_TYPE_IDS = {"FDM" => 0_i64, "SLA" => 1_i64}

      # `GET /api/printers/models`: the global model catalog, filtered by
      # `since`, `manufacturer`, `q` and `type`, then sorted and cut to `limit`.
      private def printer_models(context : HTTP::Server::Context, request : HTTP::Request) : Nil
        params = URI::Params.parse(request.query || "")
        parsed = printer_model_params(context, params)
        return unless parsed
        since, limit, manufacturer_id, query, type_ids = parsed

        records = printer_model_records_for(since, manufacturer_id, query, type_ids)
        records = sort_records(records, printer_model_sort(params["sort"]?))
        total_count = records.size
        total_pages = [(total_count / limit.to_f).ceil.to_i, 1].max

        context.response.print({
          "total_pages" => total_pages,
          "total_count" => total_count,
          "results"     => records.first(limit),
        }.to_json)
      end

      # The `since`, `limit`, `manufacturer`, `q` and `type` ids of a
      # printer-model request, or nil after answering a non-numeric manufacturer.
      private def printer_model_params(
        context : HTTP::Server::Context,
        params : URI::Params,
      ) : {Int64, Int32, Int64?, String?, Array(Int64)?}?
        since = params["since"]?.try(&.to_i64?) || 0_i64
        since = 0_i64 if since < 0
        raw_limit = params["limit"]? || params["per_page"]?
        limit = (raw_limit.try(&.to_i?) || 100).clamp(1, 100)

        manufacturer = params["manufacturer"]?.try(&.strip)
        manufacturer_id : Int64? = nil
        if manufacturer && !manufacturer.empty?
          manufacturer_id = manufacturer.to_i64?
          unless manufacturer_id
            error context, HTTP::Status::UNPROCESSABLE_ENTITY, "manufacturer is not a number"
            return
          end
        end

        query = (params["q"]? || params["query"]?).try(&.strip)
        query = nil if query.nil? || query.empty?

        type_ids = printer_model_type_ids(params["type"]?)

        {since, limit, manufacturer_id, query, type_ids}
      end

      # The numeric printer type ids of a comma-separated `type` value, or nil
      # when it is missing.
      private def printer_model_type_ids(value : String?) : Array(Int64)?
        return unless value

        value.split(',').compact_map(&.strip.to_i64?)
      end

      private def printer_model_records_for(
        since : Int64,
        manufacturer_id : Int64?,
        query : String?,
        type_ids : Array(Int64)?,
      ) : Array(JSON::Any)
        printer_model_records.select do |record|
          printer_model_match?(record, since, manufacturer_id, query, type_ids)
        end
      end

      private def printer_model_match?(
        record : JSON::Any,
        since : Int64,
        manufacturer_id : Int64?,
        query : String?,
        type_ids : Array(Int64)?,
      ) : Bool
        id = record["id"]?.try(&.as_i64?) || 0_i64
        return false if id <= since
        return false if manufacturer_id && printer_model_manufacturer_id(record) != manufacturer_id
        return false if query && !printer_model_matches?(record, query)
        return false if type_ids && !printer_model_type_match?(record, type_ids)

        true
      end

      # Whether *record* has one of *wanted* type ids, reading its FDM or SLA
      # value as a name or as the type id.
      private def printer_model_type_match?(record : JSON::Any, wanted : Array(Int64)) : Bool
        actual = record["printer_type"]?
        return false unless actual

        id = if number = actual.as_i64?
               number
             elsif text = actual.as_s?
               PRINTER_TYPE_IDS[text.upcase]? || text.to_i64?
             end
        id ? wanted.includes?(id) : false
      end

      # The Marten sort a printer-model request asks for, falling back to id.
      private def printer_model_sort(value : String?) : String
        sort = value.try(&.strip)
        return "id" if sort.nil? || sort.empty?

        descending = sort.starts_with?('-')
        sort = sort.lchop('-') if descending
        field, _, direction = sort.partition(' ')
        direction = direction.strip
        return "id" unless direction.empty? || direction == "asc" || direction == "desc"
        descending = true if direction == "desc"
        field = "id" unless PRINTER_MODEL_SORTABLE_FIELDS.includes?(field)
        descending ? "-#{field}" : field
      end

      private def printer_model_manufacturer_id(record : JSON::Any) : Int64?
        record["printer_manufacturer_id"]?.try(&.as_i64?) ||
          record["printer_manufacturer"]?.try(&.["id"]?.try(&.as_i64?))
      end

      private def printer_model_matches?(record : JSON::Any, query : String) : Bool
        needle = query.downcase
        name = record["name"]?.try(&.as_s?)
        return true if name && name.downcase.includes?(needle)

        manufacturer = printer_model_manufacturer_id(record)
        return false unless manufacturer

        printer_manufacturer_records.any? do |entry|
          next false unless entry["id"]?.try(&.as_i64?) == manufacturer

          manufacturer_name = entry["name"]?.try(&.as_s?)
          manufacturer_name ? manufacturer_name.downcase.includes?(needle) : false
        end
      end

      private def read_account(context : HTTP::Server::Context, request : HTTP::Request, path : String) : Nil
        case
        when path.starts_with?("#{Client::REQUESTS_PATH}/")
          find context, path, Client::REQUESTS_PATH, request_records
        when path == Client::FULFILLMENT_REQUESTS_PATH
          list context, request, fulfillment_request_records
        when path.starts_with?("#{Client::FULFILLMENT_REQUESTS_PATH}/")
          find_fulfillment_request context, path, fulfillment_request_records
        when path == Client::FULFILLMENT_REPORTS_PATH
          list context, request, filtered_fulfillment_reports(request)
        when path.starts_with?("#{Client::FULFILLMENT_REPORTS_PATH}/")
          find context, path, Client::FULFILLMENT_REPORTS_PATH, fulfillment_report_records
        else
          error context, HTTP::Status::NOT_FOUND, "unknown endpoint"
        end
      end

      # The report records matching the request's filters.
      private def filtered_fulfillment_reports(request : HTTP::Request) : Array(JSON::Any)
        params = URI::Params.parse(request.query || "")
        records = fulfillment_report_records

        if raw = params["fulfillment_request_id"]?
          if id = raw.to_i64?
            records = records.select { |record| report_fulfillment_request_id(record) == id }
          else
            records = [] of JSON::Any
          end
        end

        if raw = params["request_id"]?
          if id = raw.to_i64?
            records = records.select { |record| report_request_id(record) == id }
          else
            records = [] of JSON::Any
          end
        end

        records
      end

      # The fulfillment request id a report links to, by its top-level id or
      # its nested `fulfillment_request` reference.
      private def report_fulfillment_request_id(record : JSON::Any) : Int64?
        explicit_id(record["fulfillment_request_id"]?) ||
          explicit_id(record["fulfillment_request"]?.try(&.["id"]?))
      end

      # The request id a report links to.
      private def report_request_id(record : JSON::Any) : Int64?
        explicit_id(record["request_id"]?) ||
          explicit_id(record["request"]?.try(&.["id"]?))
      end

      private def explicit_id(value : JSON::Any?) : Int64?
        value.try(&.as_i64?) || value.try(&.as_s?).try(&.to_i64?)
      end

      # Writes a fulfillment request response. When no report is linked and
      # the record omits the key, exposes an empty report list like the API.
      # Linked reports stay out so the list fallback stays exercised.
      private def write_fulfillment_request(context : HTTP::Server::Context, record : JSON::Any) : Nil
        hash = record.as_h?
        if hash && !hash.has_key?("fulfillment_reports") && linked_fulfillment_reports(record).empty?
          copy = JSON.parse(record.to_json)
          copy.as_h["fulfillment_reports"] = JSON.parse("[]")
          return context.response.print(copy.to_json)
        end

        context.response.print(record.to_json)
      end

      private def linked_fulfillment_reports(record : JSON::Any) : Array(JSON::Any)
        id = explicit_id(record["id"]?)
        return [] of JSON::Any unless id

        fulfillment_report_records.select { |report| report_fulfillment_request_id(report) == id }
      end

      private def find_fulfillment_request(
        context : HTTP::Server::Context,
        path : String,
        records : Array(JSON::Any),
      ) : Nil
        id = path.lchop("#{Client::FULFILLMENT_REQUESTS_PATH}/")
        record = records.find { |entry| entry["id"]?.try(&.as_i64?).to_s == id }
        return error context, HTTP::Status::NOT_FOUND, "unknown record" unless record

        write_fulfillment_request(context, record)
      end

      private def list(context : HTTP::Server::Context, request : HTTP::Request, records : Array(JSON::Any)) : Nil
        params = URI::Params.parse(request.query || "")
        page = params["page"]?.try(&.to_i?) || 1
        per_page = params["per_page"]?.try(&.to_i?) || DEFAULT_PAGE_SIZE
        total_pages = records.empty? ? 0 : ((records.size + per_page - 1) // per_page)
        slice = records[(page - 1) * per_page, per_page]? || [] of JSON::Any

        context.response.print({
          "total_pages" => total_pages,
          "total_count" => records.size,
          "results"     => slice,
        }.to_json)
      end

      # The printer records matching the request's type filter, in the order a
      # Marten `sort` parameter asks for. Other list endpoints ignore `sort`,
      # as the real API does.
      private def sorted_printer_records(request : HTTP::Request) : Array(JSON::Any)
        params = URI::Params.parse(request.query || "")
        records = filter_printer_records(printer_records, params["printer_type"]?)
        sort = params["sort"]?
        return records unless sort

        sort_records(records, sort)
      end

      # Keeps the printers whose type matches the API's `printer_type` filter:
      # case-insensitive FDM/SLA names, comma separated. Unknown or numeric
      # names are dropped, and a filter with none left matches no record.
      private def filter_printer_records(records : Array(JSON::Any), value : String?) : Array(JSON::Any)
        value = value.try(&.strip)
        return records if value.nil? || value.empty?

        names = value.split(',').map(&.strip).reject(&.empty?)
        return records if names.empty?

        wanted = names.compact_map { |name| PRINTER_TYPE_IDS[name.upcase]? }
        records.select { |record| wanted.includes?(printer_type_id(record["printer_type"]?)) }
      end

      # The id of a printer type name or number, or nil when it names none.
      private def printer_type_id(value : String) : Int64?
        text = value.strip
        PRINTER_TYPE_IDS[text.upcase]? || text.to_i64?
      end

      # The id stored in a printer record's `printer_type` field.
      private def printer_type_id(value : JSON::Any?) : Int64?
        raw = value.try(&.raw)
        case raw
        when Int64  then raw
        when String then printer_type_id(raw)
        end
      end

      # Sorts *records* by *sort*: `field` ascending or `-field` descending.
      # Ties keep their original order in both directions.
      private def sort_records(records : Array(JSON::Any), sort : String) : Array(JSON::Any)
        descending = sort.starts_with?('-')
        field = descending ? sort.lchop('-') : sort
        return records if field.empty?

        indexed = records.map_with_index { |record, index| {record, index} }
        indexed.sort! do |left, right|
          order = compare_values(left[0][field]?, right[0][field]?)
          order = -order if descending
          order = left[1] <=> right[1] if order == 0
          order
        end
        indexed.map { |entry| entry[0] }
      end

      # Compares two JSON values: numbers numerically, anything else as
      # case-insensitive text. Nils sort last ascending, so a descending sort
      # puts them first like PostgreSQL does.
      private def compare_values(left : JSON::Any?, right : JSON::Any?) : Int32
        left_raw = left.try(&.raw)
        right_raw = right.try(&.raw)
        return 0 if left_raw.nil? && right_raw.nil?
        return 1 if left_raw.nil?
        return -1 if right_raw.nil?

        if left_number = number(left_raw)
          if right_number = number(right_raw)
            return left_number <=> right_number
          end
        end

        left_raw.to_s.downcase <=> right_raw.to_s.downcase
      end

      # The exact value of a JSON number, or `nil` for anything else.
      private def number(value) : BigDecimal?
        case value
        when Int64   then BigDecimal.new(value)
        when Float64 then BigDecimal.new(value.to_s)
        end
      end

      private def request_print_specs(context : HTTP::Server::Context, path : String) : Nil
        id = path.lchop("#{Client::REQUESTS_PATH}/").chomp("/print_specs")
        records = request_print_spec_records[id]?
        if records.nil?
          record = request_records.find { |entry| entry["id"]?.try(&.as_i64?).to_s == id }
          return error context, HTTP::Status::NOT_FOUND, "unknown record" unless record

          records = record["product_print_specs"]?.try(&.as_a?) || [] of JSON::Any
        end

        context.response.print({
          "total_pages" => 1,
          "total_count" => records.size,
          "results"     => records,
        }.to_json)
      end

      private def find(
        context : HTTP::Server::Context,
        path : String,
        prefix : String,
        records : Array(JSON::Any),
      ) : Nil
        id = path.lchop("#{prefix}/")
        record = records.find { |entry| entry["id"]?.try(&.as_i64?).to_s == id }
        return error context, HTTP::Status::NOT_FOUND, "unknown record" unless record

        context.response.print(record.to_json)
      end

      # Finds a record by its `id` or its `user_notification_id`.
      private def find_any(
        context : HTTP::Server::Context,
        path : String,
        prefix : String,
        records : Array(JSON::Any),
      ) : Nil
        id = path.lchop("#{prefix}/")
        record = records.find do |entry|
          entry["id"]?.try(&.as_i64?).to_s == id || entry["user_notification_id"]?.try(&.as_i64?).to_s == id
        end
        return error context, HTTP::Status::NOT_FOUND, "unknown record" unless record

        context.response.print(record.to_json)
      end

      # Finds a notification setting by its topic.
      private def find_topic(context : HTTP::Server::Context, path : String, records : Array(JSON::Any)) : Nil
        topic = path.lchop("#{Client::MY_NOTIFICATION_SETTINGS_PATH}/")
        record = records.find { |entry| entry["topic"]?.try(&.as_s?) == topic }
        return error context, HTTP::Status::NOT_FOUND, "unknown record" unless record

        context.response.print(record.to_json)
      end

      private def create_printer(context : HTTP::Server::Context, body : String?) : Nil
        data = begin
          JSON.parse(body || "{}")
        rescue JSON::ParseException
          return error(context, HTTP::Status::BAD_REQUEST, "invalid_payload")
        end
        return error(context, HTTP::Status::BAD_REQUEST, "invalid_payload") unless data.as_h?

        hash = data.as_h
        prefill_from_model(hash)
        errors = create_printer_errors(data)
        return invalid(context, errors) unless errors.empty?

        new_id = (printer_records.max_of? { |r| r["id"]?.try(&.as_i64?) || 0 } || 0) + 1
        record = JSON.parse(%({"id":#{new_id}}))
        hash.each do |key, value|
          record.as_h[key] = value if PRINTER_CREATE_FIELDS.includes?(key)
        end
        record.as_h["printer_type"] = JSON::Any.new(printer_type(hash["printer_type"]?))
        record.as_h["status"] = JSON::Any.new("working")
        record.as_h["moderation_state"] = JSON::Any.new(moderation_state(hash["printer_model_id"]?))
        printer_records << record
        context.response.status = HTTP::Status::CREATED
        context.response.print({"success" => true, "message" => "Success!", "id" => new_id}.to_json)
      end

      # The fields a printer model stands in for when a create sends its id.
      MODEL_PREFILL_FIELDS = %w[name x_size y_size z_size printer_type]

      # Fills the fields a create left out from the printer model it names,
      # the way the API does. Explicit values win.
      private def prefill_from_model(hash : Hash(String, JSON::Any)) : Nil
        model_id = hash["printer_model_id"]?.try do |value|
          value.as_i64? || value.as_s?.try(&.to_i64?)
        end
        return unless model_id

        model = printer_model_records.find { |record| record["id"]?.try(&.as_i64?) == model_id }
        return unless model

        MODEL_PREFILL_FIELDS.each do |field|
          value = model[field]?
          next if value.nil? || value.raw.nil?
          existing = hash[field]?
          next if existing && !existing.raw.nil?

          hash[field] = value
        end

        manufacturer_id = model["printer_manufacturer"]?.try(&.["id"]?)
        if manufacturer_id && hash["printer_manufacturer_id"]?.try(&.raw).nil?
          hash["printer_manufacturer_id"] = manufacturer_id
        end
      end

      # The fields `POST /api/user_printers` accepts.
      PRINTER_CREATE_FIELDS = %w[
        name custom_name x_size y_size z_size printer_type
        printer_manufacturer_id printer_model_id filament_size_id image_url
      ]

      # The validations the API runs before it creates a printer.
      private def create_printer_errors(data : JSON::Any) : Hash(String, Array(Tuple(String, String)))
        hash = data.as_h
        errors = Hash(String, Array(Tuple(String, String))).new

        model = hash["printer_model_id"]?
        add_printer_string_error(errors, hash, "name", required: model.nil? || model.raw.nil?)
        add_printer_string_error(errors, hash, "custom_name", required: false)
        add_printer_string_error(errors, hash, "image_url", required: false)
        add_printer_printer_type_error(errors, hash)
        {"x_size", "y_size", "z_size", "printer_manufacturer_id"}.each do |field|
          add_printer_required_error(errors, hash, field)
        end

        errors
      end

      private def add_printer_printer_type_error(
        errors : Hash(String, Array(Tuple(String, String))),
        hash : Hash(String, JSON::Any),
      ) : Nil
        value = hash["printer_type"]?
        return if value.nil? || value.raw.nil? || value.as_s?

        add_field_error(errors, "printer_type", "invalid", "This field is not valid.")
      end

      private def printer_type(value : JSON::Any?) : String
        case value.try(&.as_s?).try(&.upcase)
        when "SLA" then "SLA"
        else            "FDM"
        end
      end

      private def moderation_state(model_id : JSON::Any?) : String
        id = model_id.try(&.as_i64?) || 0
        id == 0 ? "pending" : "not_required"
      end

      private def add_printer_string_error(
        errors : Hash(String, Array(Tuple(String, String))),
        hash : Hash(String, JSON::Any),
        field : String,
        required : Bool,
      ) : Nil
        value = hash[field]?
        if value.nil? || value.raw.nil?
          add_field_error(errors, field, "null", "This field cannot be null.") if required
          return
        end

        text = value.as_s?
        if text.nil?
          add_field_error(errors, field, "invalid", "This field is not valid.")
        elsif text.empty? && required
          add_field_error(errors, field, "blank", "This field cannot be blank.")
        elsif text.size > 255
          add_field_error(errors, field, "too_long", "is too long (maximum is 255 characters)")
        end
      end

      private def add_printer_required_error(
        errors : Hash(String, Array(Tuple(String, String))),
        hash : Hash(String, JSON::Any),
        field : String,
      ) : Nil
        value = hash[field]?
        if value.nil? || value.raw.nil?
          add_field_error(errors, field, "null", "This field cannot be null.")
        elsif value.as_i64?.nil?
          add_field_error(errors, field, "invalid", "This field is not valid.")
        end
      end

      private def add_field_error(
        errors : Hash(String, Array(Tuple(String, String))),
        field : String,
        code : String,
        message : String,
      ) : Nil
        errors[field] ||= [] of Tuple(String, String)
        errors[field] << {code, message}
      end

      private def invalid(context : HTTP::Server::Context, errors : Hash(String, Array(Tuple(String, String)))) : Nil
        content = JSON.build do |json|
          json.object do
            json.field "success", false
            json.field "error" do
              json.object do
                json.field "fields" do
                  json.object do
                    errors.each do |field, entries|
                      json.field field do
                        json.array do
                          entries.each do |code, message|
                            json.object do
                              json.field "code", code
                              json.field "message", message
                            end
                          end
                        end
                      end
                    end
                  end
                end
              end
            end
          end
        end

        context.response.status = HTTP::Status::UNPROCESSABLE_ENTITY
        context.response.print(content)
      end

      private def create_fulfillment_report(context : HTTP::Server::Context, body : String?) : Nil
        data = begin
          JSON.parse(body || "{}")
        rescue JSON::ParseException
          return error(context, HTTP::Status::BAD_REQUEST, "invalid_payload")
        end
        hash = data.as_h?
        return error(context, HTTP::Status::BAD_REQUEST, "invalid_payload") unless hash

        errors = fulfillment_report_create_errors(hash)
        return invalid(context, errors) unless errors.empty?

        request_id = hash["fulfillment_request_id"].as_i64
        fulfillment_request = fulfillment_request_records.find do |entry|
          entry["id"]?.try(&.as_i64?) == request_id
        end
        return error context, HTTP::Status::NOT_FOUND, "unknown record" unless fulfillment_request

        record = build_fulfillment_report_record(next_fulfillment_report_id, hash, fulfillment_request)
        fulfillment_report_records << record

        context.response.status = HTTP::Status::CREATED
        context.response.print(record.to_json)
      end

      private def next_fulfillment_report_id : Int64
        (fulfillment_report_records.max_of? { |record| record["id"]?.try(&.as_i64?) || 0_i64 } || 0_i64) + 1
      end

      private def build_fulfillment_report_record(
        new_id : Int64,
        hash : Hash(String, JSON::Any),
        fulfillment_request : JSON::Any,
      ) : JSON::Any
        quantity = hash["quantity_sent"].as_i64
        code = "DA#{new_id.to_s.rjust(14, '0')}"
        shipping_method = "np"
        request = fulfillment_request["request"]?
        request_id = request.try(&.["id"]?) || JSON.parse("1")
        request_product = request.try(&.["product"]?) || JSON.parse("{}")

        record = JSON.parse(%({"id":#{new_id}}))
        target = record.as_h
        target["code"] = JSON::Any.new(code)
        target["quality"] = JSON::Any.new("unknown")
        target["quality_notes"] = JSON::Any.new(nil)
        target["pressman_quantity_sent"] = JSON::Any.new(0_i64)
        target["quantity_sent"] = JSON::Any.new(quantity)
        target["product_print_weight"] = JSON::Any.new("23.12")
        target["weight"] = JSON::Any.new(sprintf("%.2f", quantity * 23.12))
        target["ttn"] = JSON::Any.new(nil)
        target["ttn_status"] = JSON::Any.new("untracked")
        target["shipping_method"] = JSON::Any.new(shipping_method)
        target["fulfillment_request_comment"] = JSON::Any.new(hash["fulfillment_request_comment"]?.try(&.as_s?))
        target["fulfillment_request"] = JSON.parse(%({"id":#{hash["fulfillment_request_id"].as_i64}}))
        target["request"] = JSON.parse(%({"id":#{request_id.to_json}}))
        target["request_product"] = request_product
        target["images"] = JSON.parse("[]")
        target["check_quality_images"] = JSON.parse("[]")
        target["tracking_entries"] = JSON.parse("[]")
        target["created_at"] = JSON::Any.new(Time.utc.to_rfc3339)
        record
      end

      # The validations the API runs before it creates a fulfillment report.
      private def fulfillment_report_create_errors(
        hash : Hash(String, JSON::Any),
      ) : Hash(String, Array(Tuple(String, String)))
        errors = Hash(String, Array(Tuple(String, String))).new
        add_fulfillment_report_request_error(errors, hash)
        add_fulfillment_report_quantity_error(errors, hash)
        add_fulfillment_report_comment_error(errors, hash)
        errors
      end

      private def add_fulfillment_report_request_error(
        errors : Hash(String, Array(Tuple(String, String))),
        hash : Hash(String, JSON::Any),
      ) : Nil
        value = hash["fulfillment_request_id"]?
        if value.nil? || value.raw.nil?
          add_field_error(errors, "fulfillment_request_id", "presence", "is missing")
        elsif (number = value.as_i64?).nil?
          add_field_error(errors, "fulfillment_request_id", "invalid", "is not a number")
        elsif number <= 0
          add_field_error(errors, "fulfillment_request_id", "greater_than", "must be greater than 0")
        end
      end

      private def add_fulfillment_report_quantity_error(
        errors : Hash(String, Array(Tuple(String, String))),
        hash : Hash(String, JSON::Any),
      ) : Nil
        value = hash["quantity_sent"]?
        if value.nil? || value.raw.nil?
          add_field_error(errors, "quantity_sent", "presence", "is missing")
        elsif (number = value.as_i64?).nil?
          add_field_error(errors, "quantity_sent", "invalid", "is not a number")
        elsif number <= 0
          add_field_error(errors, "quantity_sent", "greater_than", "must be greater than 0")
        elsif number > 100000
          add_field_error(errors, "quantity_sent", "less_than_or_equal_to", "must be less than or equal to 100000")
        end
      end

      private def add_fulfillment_report_comment_error(
        errors : Hash(String, Array(Tuple(String, String))),
        hash : Hash(String, JSON::Any),
      ) : Nil
        comment = hash["fulfillment_request_comment"]?
        return unless comment

        text = comment.as_s?
        if text.nil?
          add_field_error(errors, "fulfillment_request_comment", "invalid", "is not valid")
        elsif text.size > 2000
          add_field_error(errors, "fulfillment_request_comment", "too_long", "is too long (maximum is 2000 characters)")
        end
      end

      FULFILLMENT_REPORT_SHIPPING_METHODS = %w[
        unknown np datn personal meest ukrposhta globalpost dhl dpd fedex ups in_post
      ]

      FULFILLMENT_REPORT_TTN_PATTERN = /\A[a-zA-Z0-9_+()@,. \- \p{Cyrillic}]*\z/

      # `PUT /api/fulfillment_reports/:id`: updates one fulfillment report and
      # returns the record, as the API does.
      private def update_fulfillment_report(context : HTTP::Server::Context, path : String, body : String?) : Nil
        id = path.lchop("#{Client::FULFILLMENT_REPORTS_PATH}/")
        record = fulfillment_report_records.find { |entry| entry["id"]?.try(&.as_i64?).to_s == id }
        return error context, HTTP::Status::NOT_FOUND, "unknown record" unless record

        data = begin
          JSON.parse(body || "{}")
        rescue JSON::ParseException
          return error(context, HTTP::Status::UNPROCESSABLE_ENTITY, "invalid payload")
        end
        hash = data.as_h?
        return error(context, HTTP::Status::UNPROCESSABLE_ENTITY, "invalid payload") unless hash

        errors = fulfillment_report_update_errors(hash)
        return invalid(context, errors) unless errors.empty?

        apply_fulfillment_report_update(record, hash)
        context.response.print(record.to_json)
      end

      # The validations the API runs before it updates a fulfillment report.
      private def fulfillment_report_update_errors(
        hash : Hash(String, JSON::Any),
      ) : Hash(String, Array(Tuple(String, String)))
        errors = Hash(String, Array(Tuple(String, String))).new
        validate_fulfillment_report_ttn(errors, hash)
        validate_fulfillment_report_shipping_method(errors, hash)
        validate_fulfillment_report_update_quantity(errors, hash)
        validate_fulfillment_report_update_comment(errors, hash)
        errors
      end

      private def validate_fulfillment_report_ttn(
        errors : Hash(String, Array(Tuple(String, String))),
        hash : Hash(String, JSON::Any),
      ) : Nil
        return unless value = hash["ttn"]?

        text = value.as_s?
        if text.nil? || !text.matches?(FULFILLMENT_REPORT_TTN_PATTERN)
          add_field_error(errors, "ttn", "invalid", "is not valid")
        end
      end

      private def validate_fulfillment_report_shipping_method(
        errors : Hash(String, Array(Tuple(String, String))),
        hash : Hash(String, JSON::Any),
      ) : Nil
        return unless value = hash["shipping_method"]?

        text = value.as_s?
        unless text && FULFILLMENT_REPORT_SHIPPING_METHODS.includes?(text)
          add_field_error(errors, "shipping_method", "values", "does not have a valid value")
        end
      end

      private def validate_fulfillment_report_update_quantity(
        errors : Hash(String, Array(Tuple(String, String))),
        hash : Hash(String, JSON::Any),
      ) : Nil
        return unless value = hash["quantity_sent"]?

        number = value.as_i64?
        if number.nil?
          add_field_error(errors, "quantity_sent", "invalid", "is not a number")
        elsif number <= 0
          add_field_error(errors, "quantity_sent", "greater_than", "must be greater than 0")
        elsif number > 100000
          add_field_error(errors, "quantity_sent", "less_than_or_equal_to", "must be less than or equal to 100000")
        end
      end

      private def validate_fulfillment_report_update_comment(
        errors : Hash(String, Array(Tuple(String, String))),
        hash : Hash(String, JSON::Any),
      ) : Nil
        return unless value = hash["fulfillment_request_comment"]?

        text = value.as_s?
        if text.nil?
          add_field_error(errors, "fulfillment_request_comment", "invalid", "is not valid")
        elsif text.size > 2000
          add_field_error(errors, "fulfillment_request_comment", "too_long", "is too long (maximum is 2000 characters)")
        end
      end

      private def apply_fulfillment_report_update(record : JSON::Any, hash : Hash(String, JSON::Any)) : Nil
        target = record.as_h
        if value = hash["shipping_method"]?
          if text = value.as_s?
            target["shipping_method"] = JSON::Any.new(text)
          end
        end
        if value = hash["quantity_sent"]?
          if number = value.as_i64?
            target["quantity_sent"] = JSON::Any.new(number)
          end
        end
        if value = hash["fulfillment_request_comment"]?
          if text = value.as_s?
            target["fulfillment_request_comment"] = JSON::Any.new(text)
          end
        end
        update_fulfillment_report_ttn(target, hash)
      end

      private def update_fulfillment_report_ttn(target : Hash(String, JSON::Any), hash : Hash(String, JSON::Any)) : Nil
        shipping_method = target["shipping_method"]?.try(&.as_s?)
        old_ttn = target["ttn"]?.try(&.as_s?)

        if value = hash["ttn"]?
          if text = value.as_s?
            target["ttn"] = JSON::Any.new(normalize_fulfillment_report_ttn(text, shipping_method))
          end
        elsif shipping_method == "np" && old_ttn
          target["ttn"] = JSON::Any.new(old_ttn.tr(" -.", ""))
        end

        new_ttn = target["ttn"]?.try(&.as_s?)
        if new_ttn && !new_ttn.empty? && new_ttn != old_ttn
          target["ttn_status"] = JSON::Any.new("untracked")
        end
      end

      private def normalize_fulfillment_report_ttn(ttn : String, shipping_method : String?) : String
        value = ttn.strip
        value = value.upcase if value.matches?(/\A[a-z0-9]+\z/i)
        value = value.tr(" -.", "") if shipping_method == "np"
        value
      end

      # The fields `PUT /api/fulfillment_requests/:id` accepts, and the record
      # key each one changes.
      FULFILLMENT_REQUEST_UPDATE_FIELDS = {
        "reserved"              => "reserved",
        "printed"               => "printed",
        "archived"              => "archived",
        "time_to_print"         => "time_to_print",
        "printer_model_id"      => "printer_model_id",
        "quality_check_comment" => "quality_check_comment",
      }

      # The validations the API runs before it creates a fulfillment request.
      private def fulfillment_request_create_errors(
        hash : Hash(String, JSON::Any),
      ) : Hash(String, Array(Tuple(String, String)))
        errors = Hash(String, Array(Tuple(String, String))).new
        validate_fulfillment_request_id(errors, hash)
        validate_fulfillment_request_quantity(errors, hash)
        validate_fulfillment_request_optional_integers(errors, hash)
        errors
      end

      private def validate_fulfillment_request_id(
        errors : Hash(String, Array(Tuple(String, String))),
        hash : Hash(String, JSON::Any),
      ) : Nil
        value = hash["request_id"]?
        if value.nil? || value.raw.nil?
          add_field_error(errors, "request_id", "presence", "is missing")
        elsif fulfillment_request_integer(value).nil?
          add_field_error(errors, "request_id", "invalid", "is not a number")
        end
      end

      private def validate_fulfillment_request_quantity(
        errors : Hash(String, Array(Tuple(String, String))),
        hash : Hash(String, JSON::Any),
      ) : Nil
        value = hash["reserved_quantity"]?
        if value.nil? || value.raw.nil?
          add_field_error(errors, "reserved_quantity", "presence", "is missing")
          add_field_error(errors, "reserved_quantity", "values", "does not have a valid value")
          return
        end

        number = fulfillment_request_integer(value)
        if number.nil?
          add_field_error(errors, "reserved_quantity", "invalid", "is not a number")
        elsif number < 1 || number > 100_000
          add_field_error(errors, "reserved_quantity", "values", "does not have a valid value")
        end
      end

      private def validate_fulfillment_request_optional_integers(
        errors : Hash(String, Array(Tuple(String, String))),
        hash : Hash(String, JSON::Any),
      ) : Nil
        {"time_to_print", "printer_id"}.each do |field|
          value = hash[field]?
          next if value.nil? || value.raw.nil?
          if fulfillment_request_integer(value).nil?
            add_field_error(errors, field, "invalid", "is not a number")
          end
        end
      end

      private def create_fulfillment_request(context : HTTP::Server::Context, body : String?) : Nil
        data = begin
          JSON.parse(body || "{}")
        rescue JSON::ParseException
          return error(context, HTTP::Status::UNPROCESSABLE_ENTITY, "invalid payload")
        end
        hash = data.as_h?
        return error(context, HTTP::Status::UNPROCESSABLE_ENTITY, "invalid payload") unless hash

        errors = fulfillment_request_create_errors(hash)
        return invalid(context, errors) unless errors.empty?

        request_id = hash["request_id"]?.try { |value| fulfillment_request_integer(value) }
        return error(context, HTTP::Status::UNPROCESSABLE_ENTITY, "invalid payload") unless request_id
        quantity = hash["reserved_quantity"]?.try { |value| fulfillment_request_integer(value) }
        return error(context, HTTP::Status::UNPROCESSABLE_ENTITY, "invalid payload") unless quantity

        request = request_records.find { |entry| entry["id"]?.try(&.as_i64?) == request_id }
        return error(context, HTTP::Status::NOT_FOUND, "unknown record") unless request

        record = build_fulfillment_request_record(request, hash, request_id, quantity)
        fulfillment_request_records << record
        context.response.status = HTTP::Status::CREATED
        write_fulfillment_request(context, record)
      end

      private def build_fulfillment_request_record(
        request : JSON::Any,
        hash : Hash(String, JSON::Any),
        request_id : Int64,
        quantity : Int64,
      ) : JSON::Any
        new_id = (fulfillment_request_records.max_of? { |record| record["id"]?.try(&.as_i64?) || 0_i64 } || 0_i64) + 1
        now = Time.utc.to_rfc3339

        record = JSON.parse(%({"id":#{new_id}}))
        target = record.as_h
        target["state"] = JSON::Any.new("application")
        target["request"] = request
        target["archived"] = JSON::Any.new(false)
        target["quality_check_passed"] = JSON::Any.new(false)
        target["reserved"] = JSON::Any.new(quantity)
        target["printed"] = JSON::Any.new(0_i64)
        target["shipped"] = JSON::Any.new(0_i64)
        target["request_id"] = JSON::Any.new(request_id)
        target["reserved_quantity"] = JSON::Any.new(quantity)
        target["fullfilled_quantity"] = JSON::Any.new(0_i64)
        target["created_at"] = JSON::Any.new(now)
        target["updated_at"] = JSON::Any.new(now)
        add_fulfillment_request_optional_fields(target, hash)
        record
      end

      private def add_fulfillment_request_optional_fields(
        target : Hash(String, JSON::Any),
        hash : Hash(String, JSON::Any),
      ) : Nil
        {"time_to_print", "printer_id"}.each do |field|
          value = hash[field]?
          next unless value
          number = fulfillment_request_integer(value)
          target[field] = JSON::Any.new(number) if number
        end
      end

      # The states `POST /api/fulfillment_requests/:id/cancel` accepts.
      FULFILLMENT_REQUEST_CANCELABLE_STATES = %w[application accepted rejected]

      # `POST /api/fulfillment_requests/:id/cancel`: cancels one request and
      # optionally archives it.
      private def cancel_fulfillment_request(context : HTTP::Server::Context, path : String, body : String?) : Nil
        id = path.lchop("#{Client::FULFILLMENT_REQUESTS_PATH}/").chomp("/cancel")
        record = fulfillment_request_records.find { |entry| entry["id"]?.try(&.as_i64?).to_s == id }
        state = record.try(&.["state"]?).try(&.as_s?)
        unless record && state && FULFILLMENT_REQUEST_CANCELABLE_STATES.includes?(state)
          return error context, HTTP::Status::NOT_FOUND, "unknown record"
        end

        data = begin
          JSON.parse(body || "{}")
        rescue JSON::ParseException
          return error context, HTTP::Status::UNPROCESSABLE_ENTITY, "invalid payload"
        end
        hash = data.as_h?
        return error context, HTTP::Status::UNPROCESSABLE_ENTITY, "invalid payload" unless hash

        archived = false
        if value = hash["archived"]?
          flag = fulfillment_request_boolean(value)
          if flag.nil?
            errors = Hash(String, Array(Tuple(String, String))).new
            add_field_error(errors, "archived", "invalid", "is not valid")
            return invalid(context, errors)
          else
            archived = flag
          end
        end

        target = record.as_h
        shipped = if raw = target["shipped"]?
                    fulfillment_request_integer(raw) || 0_i64
                  else
                    0_i64
                  end
        target["state"] = JSON::Any.new("cancelled")
        target["archived"] = JSON::Any.new(archived)
        target["reserved"] = JSON::Any.new(shipped)
        target["printed"] = JSON::Any.new(shipped)
        target["reserved_quantity"] = JSON::Any.new(shipped)
        target["fullfilled_quantity"] = JSON::Any.new(shipped)
        target["updated_at"] = JSON::Any.new(Time.utc.to_rfc3339)

        context.response.status = HTTP::Status::CREATED
        write_fulfillment_request(context, record)
      end

      private def update_fulfillment_request(context : HTTP::Server::Context, path : String, body : String?) : Nil
        id = path.lchop("#{Client::FULFILLMENT_REQUESTS_PATH}/")
        record = fulfillment_request_records.find { |entry| entry["id"]?.try(&.as_i64?).to_s == id }
        return error context, HTTP::Status::NOT_FOUND, "unknown record" unless record

        data = begin
          JSON.parse(body || "{}")
        rescue JSON::ParseException
          return error context, HTTP::Status::UNPROCESSABLE_ENTITY, "invalid payload"
        end
        hash = data.as_h?
        return error context, HTTP::Status::UNPROCESSABLE_ENTITY, "invalid payload" unless hash

        errors = fulfillment_request_update_errors(hash)
        return invalid(context, errors) unless errors.empty?

        apply_fulfillment_request_update(record, hash)
        write_fulfillment_request(context, record)
      end

      # The validations the API runs before it updates a fulfillment request.
      private def fulfillment_request_update_errors(
        hash : Hash(String, JSON::Any),
      ) : Hash(String, Array(Tuple(String, String)))
        errors = Hash(String, Array(Tuple(String, String))).new

        {"reserved" => "reserved_quantity", "printed" => "fullfilled_quantity"}.each do |field, column|
          value = hash[field]?
          next unless value
          number = fulfillment_request_integer(value)
          if number.nil?
            add_field_error(errors, field, "invalid", "is not a number")
          elsif number < 0
            add_field_error(errors, column, "greater_than_or_equal_to", "must be greater than or equal to 0")
          end
        end

        {"time_to_print", "printer_model_id"}.each do |field|
          value = hash[field]?
          next unless value
          if fulfillment_request_integer(value).nil?
            add_field_error(errors, field, "invalid", "is not a number")
          end
        end

        {"archived", "touch"}.each do |field|
          value = hash[field]?
          next unless value
          if fulfillment_request_boolean(value).nil?
            add_field_error(errors, field, "invalid", "is not valid")
          end
        end

        if value = hash["quality_check_comment"]?
          text = value.as_s?
          if text.nil?
            add_field_error(errors, "quality_check_comment", "invalid", "is not valid")
          elsif text.size > 2000
            add_field_error(errors, "quality_check_comment", "too_long", "is too long (maximum is 2000 characters)")
          end
        end

        errors
      end

      private def fulfillment_request_integer(value : JSON::Any) : Int64?
        if number = value.as_i64?
          return number
        end

        text = value.as_s?
        return unless text && text.matches?(/\A[+-]?\d+\z/)

        text.to_i64?
      end

      private def fulfillment_request_boolean(value : JSON::Any) : Bool?
        case value.raw
        when Bool
          return value.as_bool
        when String
          return true if value.as_s == "true"
          return false if value.as_s == "false"
        end
        nil
      end

      private def apply_fulfillment_request_update(record : JSON::Any, hash : Hash(String, JSON::Any)) : Nil
        target = record.as_h
        # A cancelled request keeps only the archive flag, as the API does.
        fields = target["state"]?.try(&.as_s?) == "cancelled" ? {"archived" => "archived"} : FULFILLMENT_REQUEST_UPDATE_FIELDS
        fields.each do |field, key|
          value = hash[field]?
          next unless value
          target[key] = fulfillment_request_update_value(field, value)
        end
        sync_fulfillment_request_state(target)
        target["updated_at"] = JSON::Any.new(Time.utc.to_rfc3339)
      end

      # Mirrors the model callback after a save: an active request with enough
      # shipped becomes fulfilled, and an archived active request becomes
      # cancelled. Both reset the counters to the shipped quantity.
      private def sync_fulfillment_request_state(target : Hash(String, JSON::Any)) : Nil
        state = target["state"]?.try(&.as_s?)
        return unless state == "application" || state == "accepted"

        shipped = target["shipped"]?.try(&.as_i64?) || 0_i64
        reserved = target["reserved"]?.try(&.as_i64?) || 0_i64
        if reserved > 0 && shipped >= reserved
          set_fulfillment_request_state(target, "fulfilled", shipped)
        elsif target["archived"]?.try(&.as_bool?)
          set_fulfillment_request_state(target, "cancelled", shipped)
        end
      end

      private def set_fulfillment_request_state(
        target : Hash(String, JSON::Any),
        state : String,
        shipped : Int64,
      ) : Nil
        target["state"] = JSON::Any.new(state)
        target["reserved"] = JSON::Any.new(shipped)
        target["printed"] = JSON::Any.new(shipped)
        target["shipped"] = JSON::Any.new(shipped)
      end

      private def fulfillment_request_update_value(field : String, value : JSON::Any) : JSON::Any
        case field
        when "reserved", "printed", "time_to_print", "printer_model_id"
          number = fulfillment_request_integer(value)
          return JSON::Any.new(number) unless number.nil?
        when "archived"
          flag = fulfillment_request_boolean(value)
          return JSON::Any.new(flag) unless flag.nil?
        else
          text = value.as_s?
          return JSON::Any.new(text) unless text.nil?
        end
        JSON::Any.new(nil)
      end

      # The attachment name each record type accepts.
      ATTACHMENT_NAMES = {
        "FulfillmentRequest" => "quality_checks",
        "FulfillmentReport"  => "images",
      }

      # `POST /api/attachments`: uploads one quality check file to a fulfillment
      # request or one image to a fulfillment report.
      private def create_attachment(context : HTTP::Server::Context, request : HTTP::Request, body : String?) : Nil
        parsed = attachment_upload(request, body)
        return error(context, HTTP::Status::BAD_REQUEST, "invalid payload") unless parsed

        fields, filename, content_type, size = parsed
        errors = attachment_upload_errors(fields)
        return invalid(context, errors) unless errors.empty?

        record_type = fields["record_type"]?
        record_id = attachment_record_id(fields)
        return error(context, HTTP::Status::BAD_REQUEST, "invalid payload") unless record_type && record_id

        record = find_attachment_record(record_type, record_id)
        return attachment_not_found(context) unless record

        errors = attachment_file_errors(fields, filename, content_type, size)
        return invalid(context, errors) unless errors.empty?
        return unless filename && content_type

        now = Time.utc.to_rfc3339
        attachment = build_attachment_record(filename, content_type, size, now)
        attachment_records << attachment
        attach_to_record(record, record_type, attachment, now)
        context.response.status = HTTP::Status::CREATED
        context.response.print(attachment.to_json)
      end

      private def find_attachment_record(record_type : String, record_id : Int64) : JSON::Any?
        records = case record_type
                  when "FulfillmentRequest" then fulfillment_request_records
                  when "FulfillmentReport"  then fulfillment_report_records
                  else                           return
                  end

        records.find { |entry| entry["id"]?.try(&.as_i64?) == record_id }
      end

      private def attach_to_record(
        record : JSON::Any,
        record_type : String,
        attachment : JSON::Any,
        now : String,
      ) : Nil
        case record_type
        when "FulfillmentRequest" then add_quality_check(record, attachment, now)
        when "FulfillmentReport"  then add_report_image(record, attachment)
        end
      end

      private def attachment_upload(
        request : HTTP::Request,
        body : String?,
      ) : {Hash(String, String), String?, String?, Int64}?
        content_header = request.headers["Content-Type"]?
        boundary = content_header.try { |header| MIME::Multipart.parse_boundary(header) }
        return unless boundary && body

        fields = {} of String => String
        filename : String? = nil
        content_type : String? = nil
        size = 0_i64
        HTTP::FormData.parse(IO::Memory.new(body), boundary) do |part|
          content = part.body.gets_to_end
          if part.name == "file"
            filename = part.filename
            content_type = part.headers["Content-Type"]? || "application/octet-stream"
            size = content.bytesize.to_i64
          else
            fields[part.name] = content
          end
        end
        {fields, filename, content_type, size}
      rescue HTTP::FormData::Error | MIME::Multipart::Error
        nil
      end

      private def attachment_upload_errors(
        fields : Hash(String, String),
      ) : Hash(String, Array(Tuple(String, String)))
        errors = Hash(String, Array(Tuple(String, String))).new

        record_type = fields["record_type"]?
        if record_type.nil? || record_type.empty?
          add_field_error(errors, "record_type", "presence", "is missing")
        elsif !ATTACHMENT_NAMES.has_key?(record_type)
          add_field_error(errors, "record_type", "values", "does not have a valid value")
        end

        record_id = fields["record_id"]?
        if record_id.nil? || record_id.empty?
          add_field_error(errors, "record_id", "presence", "is missing")
        elsif attachment_record_id(fields).nil?
          add_field_error(errors, "record_id", "invalid", "is not a number")
        end

        name = fields["name"]?
        if name.nil? || name.empty?
          add_field_error(errors, "name", "presence", "is missing")
        elsif record_type && (expected = ATTACHMENT_NAMES[record_type]?) && name != expected
          add_field_error(errors, "name", "values", "does not have a valid value")
        end

        errors
      end

      private def attachment_record_id(fields : Hash(String, String)) : Int64?
        text = fields["record_id"]?
        return unless text && text.matches?(/\A[+-]?\d+\z/)

        text.to_i64?
      end

      private def attachment_file_errors(
        fields : Hash(String, String),
        filename : String?,
        content_type : String?,
        size : Int64,
      ) : Hash(String, Array(Tuple(String, String)))
        errors = Hash(String, Array(Tuple(String, String))).new
        if filename.nil? || filename.empty?
          add_field_error(errors, "base", "no_file", "No file provided")
          return errors
        end

        field = fields["name"]? || "images"
        media_type = content_type || "application/octet-stream"
        allowed = if fields["record_type"]? == "FulfillmentReport"
                    Client::ATTACHMENT_IMAGE_CONTENT_TYPES
                  else
                    Client::ATTACHMENT_CONTENT_TYPES.values
                  end
        if !allowed.includes?(media_type)
          add_field_error(errors, field, "content_type_invalid", "has an invalid content type")
        end
        if fields["record_type"]? != "FulfillmentReport" && size >= Client::ATTACHMENT_MAX_BYTES
          add_field_error(errors, field, "file_size_not_less_than", "is too large")
        end

        errors
      end

      private def build_attachment_record(
        filename : String,
        content_type : String,
        size : Int64,
        now : String,
      ) : JSON::Any
        new_id = (attachment_records.max_of? { |record| record["id"]?.try(&.as_i64?) || 0_i64 } || 0_i64) + 1
        name = File.basename(filename)
        record = JSON.parse(%({"id":#{new_id}}))
        target = record.as_h
        target["filename"] = JSON::Any.new(name)
        target["content_type"] = JSON::Any.new(content_type)
        target["byte_size"] = JSON::Any.new(size)
        url = "https://files.example.test/attachments/#{new_id}/#{URI.encode_path_segment(name)}"
        if content_type.starts_with?("image/")
          target["url"] = JSON::Any.new(url)
          target["created_at"] = JSON::Any.new(now)
          target["thumb_url"] = JSON::Any.new("#{url}?variant=thumb")
          target["medium_url"] = JSON::Any.new("#{url}?variant=medium")
          target["landing_url"] = JSON::Any.new("#{url}?variant=landing")
          target["big_landing_url"] = JSON::Any.new("#{url}?variant=big_landing")
        else
          target["download_url"] = JSON::Any.new(url)
          target["created_at"] = JSON::Any.new(now)
        end
        record
      end

      private def add_quality_check(
        request : JSON::Any,
        attachment : JSON::Any,
        now : String,
      ) : Nil
        target = request.as_h
        state = target["state"]?.try(&.as_s?)
        if state == "accepted" || state == "rejected"
          target["state"] = JSON::Any.new("application")
          target["updated_at"] = JSON::Any.new(now)
        end
        checks = target["quality_checks"]?.try(&.as_a?) || [] of JSON::Any
        target["quality_checks"] = JSON.parse((checks + [attachment]).to_json)
      end

      private def add_report_image(report : JSON::Any, attachment : JSON::Any) : Nil
        target = report.as_h
        images = target["images"]?.try(&.as_a?) || [] of JSON::Any
        target["images"] = JSON.parse((images + [attachment]).to_json)
      end

      private def attachment_not_found(context : HTTP::Server::Context) : Nil
        context.response.status = HTTP::Status::NOT_FOUND
        context.response.print({
          "success" => false,
          "error"   => {"code" => "not_found", "message" => "Not Found"},
        }.to_json)
      end

      # `DELETE /api/attachments/:id`: removes one attachment.
      private def delete_attachment(context : HTTP::Server::Context, path : String) : Nil
        id = path.lchop("#{Client::ATTACHMENTS_PATH}/").to_i64?
        index = id ? attachment_records.index { |entry| entry["id"]?.try(&.as_i64?) == id } : nil
        return attachment_not_found(context) unless index

        attachment = attachment_records.delete_at(index)
        attachment_id = attachment["id"]?.try(&.as_i64?)
        remove_attachment_from_records(fulfillment_request_records, "quality_checks", attachment_id)
        remove_attachment_from_records(fulfillment_report_records, "images", attachment_id)
        context.response.print({"success" => true, "message" => "Success"}.to_json)
      end

      private def remove_attachment_from_records(
        records : Array(JSON::Any),
        field : String,
        attachment_id : Int64?,
      ) : Nil
        records.each do |entry|
          items = entry[field]?.try(&.as_a?)
          next unless items

          kept = items.reject { |item| item["id"]?.try(&.as_i64?) == attachment_id }
          entry.as_h[field] = JSON.parse(kept.to_json)
        end
      end

      private def update_printer(context : HTTP::Server::Context, path : String, body : String?) : Nil
        id = path.lchop("#{Client::USER_PRINTERS_PATH}/")
        data = JSON.parse(body || "{}")
        record = printer_records.find { |entry| entry["id"]?.try(&.as_i64?).to_s == id }
        if record.nil?
          error context, HTTP::Status::NOT_FOUND, "unknown record"
          return
        end
        if hash = data.as_h?
          hash.each { |k, v| record.as_h[k] = v }
        end
        context.response.print({"success" => true, "message" => "Success!"}.to_json)
      end

      private def printer_status(context : HTTP::Server::Context, path : String, body : String?) : Nil
        id = path.lchop("#{Client::USER_PRINTERS_PATH}/status/")
        data = JSON.parse(body || "{}")
        record = printer_records.find { |entry| entry["id"]?.try(&.as_i64?).to_s == id }
        if record.nil?
          error context, HTTP::Status::NOT_FOUND, "unknown record"
          return
        end
        if status = data["status"]?
          record.as_h["status"] = status
        end
        context.response.print(record.to_json)
      end

      private def delete_printer(context : HTTP::Server::Context, path : String) : Nil
        id = path.lchop("#{Client::USER_PRINTERS_PATH}/")
        printer_records.reject! { |r| r["id"]?.try(&.as_i64?).to_s == id }
        context.response.print({"success" => true, "message" => "Success!"}.to_json)
      end

      # `PATCH /api/my/user_notifications/:id`: marks read or snoozes one.
      private def update_user_notification(context : HTTP::Server::Context, path : String, body : String?) : Nil
        id = path.lchop("#{Client::MY_USER_NOTIFICATIONS_PATH}/")
        record = user_notification_records.find { |entry| entry["id"]?.try(&.as_i64?).to_s == id }
        return error context, HTTP::Status::NOT_FOUND, "unknown record" unless record

        data = begin
          JSON.parse(body || "{}")
        rescue JSON::ParseException
          return error context, HTTP::Status::UNPROCESSABLE_ENTITY, "invalid payload"
        end
        if status = data["status"]?
          record.as_h["status"] = status
          record.as_h["snooze_until"] = JSON.parse("null") if status.as_s? == "read"
        end

        context.response.print({"success" => true, "message" => "Success!"}.to_json)
      end

      # `POST /api/my/user_notifications/:id/respond`: stores a poll answer.
      private def respond_user_notification(context : HTTP::Server::Context, path : String, body : String?) : Nil
        id = path.lchop("#{Client::MY_USER_NOTIFICATIONS_PATH}/").chomp("/respond")
        record = user_notification_records.find { |entry| entry["id"]?.try(&.as_i64?).to_s == id }
        return error context, HTTP::Status::NOT_FOUND, "unknown record" unless record

        data = begin
          JSON.parse(body || "{}")
        rescue JSON::ParseException
          return error context, HTTP::Status::UNPROCESSABLE_ENTITY, "invalid payload"
        end
        if selected = data["selected_options"]?
          record.as_h["response"] = JSON.parse(%({"selected_options":#{selected.to_json}}))
          record.as_h["status"] = JSON::Any.new("read")
        end

        context.response.status = HTTP::Status::CREATED
        context.response.print({"success" => true, "message" => "Success!"}.to_json)
      end

      # `PUT /api/my/settings/notifications/:topic`: changes the given channels.
      private def update_notification_setting(context : HTTP::Server::Context, path : String, body : String?) : Nil
        topic = path.lchop("#{Client::MY_NOTIFICATION_SETTINGS_PATH}/")
        record = notification_setting_records.find { |entry| entry["topic"]?.try(&.as_s?) == topic }
        return error context, HTTP::Status::NOT_FOUND, "unknown record" unless record

        data = begin
          JSON.parse(body || "{}")
        rescue JSON::ParseException
          return error context, HTTP::Status::UNPROCESSABLE_ENTITY, "invalid payload"
        end
        hash = record.as_h
        {"email", "telegram", "in_app"}.each do |field|
          value = data[field]?
          hash[field] = value if value
        end

        context.response.print({"success" => true, "message" => "Success!"}.to_json)
      end

      # The discussion endpoints this server answers, with their records and
      # the fields a create or update may set.
      private def discussion_base(path : String) : {String, Array(JSON::Any), Array(String)}?
        if path == Client::DISCUSSION_THREADS_PATH || path.starts_with?("#{Client::DISCUSSION_THREADS_PATH}/")
          {Client::DISCUSSION_THREADS_PATH, discussion_thread_records, DISCUSSION_THREAD_FIELDS}
        elsif path == Client::DISCUSSION_ANSWERS_PATH || path.starts_with?("#{Client::DISCUSSION_ANSWERS_PATH}/")
          {Client::DISCUSSION_ANSWERS_PATH, discussion_answer_records, DISCUSSION_ANSWER_FIELDS}
        elsif path == Client::DISCUSSION_COMMENTS_PATH || path.starts_with?("#{Client::DISCUSSION_COMMENTS_PATH}/")
          {Client::DISCUSSION_COMMENTS_PATH, discussion_comment_records, DISCUSSION_COMMENT_FIELDS}
        end
      end

      DISCUSSION_THREAD_FIELDS  = %w[title content discussable_type discussable_id]
      DISCUSSION_ANSWER_FIELDS  = %w[content discussion_thread_id]
      DISCUSSION_COMMENT_FIELDS = %w[content commentable_type commentable_id parent_comment_id rating pros cons public]

      private def discussion?(path : String) : Bool
        !discussion_base(path).nil?
      end

      private def discussion_vote?(path : String) : Bool
        return false unless discussion?(path)

        path.ends_with?("/like") || path.ends_with?("/dislike")
      end

      # The id of a discussion path, dropping an action suffix such as `like`.
      private def discussion_id(prefix : String, path : String) : String
        path.lchop("#{prefix}/").split('/').first
      end

      private def discussion_list(
        context : HTTP::Server::Context,
        request : HTTP::Request,
        records : Array(JSON::Any),
      ) : Nil
        params = URI::Params.parse(request.query || "")
        matching = records.select do |record|
          hash = record.as_h?
          next false unless hash

          params.all? do |name, value|
            next true if %w[page per_page sort].includes?(name)
            field = hash[name]?
            field.nil? || json_text(field) == value
          end
        end

        list context, request, matching
      end

      private def json_text(value : JSON::Any) : String
        case value.raw
        when String then value.as_s
        when Int64  then value.as_i64.to_s
        when Bool   then value.as_bool.to_s
        else             value.to_json
        end
      end

      private def discussion_create(context : HTTP::Server::Context, path : String, body : String?) : Nil
        base = discussion_base(path)
        return unless base
        prefix, records, fields = base
        if path != prefix
          return error context, HTTP::Status::NOT_FOUND, "unknown endpoint"
        end

        data = begin
          JSON.parse(body || "{}")
        rescue JSON::ParseException
          return error(context, HTTP::Status::BAD_REQUEST, "invalid_payload")
        end
        hash = data.as_h?
        return error(context, HTTP::Status::BAD_REQUEST, "invalid_payload") unless hash

        new_id = (records.max_of? { |record| record["id"]?.try(&.as_i64?) || 0_i64 } || 0_i64) + 1
        record = JSON.parse(%({"id":#{new_id}}))
        target = record.as_h
        fields.each do |field|
          value = hash[field]?
          target[field] = value if value
        end
        seed_discussion(record, prefix)
        records << record

        context.response.status = HTTP::Status::CREATED
        context.response.print({"success" => true, "message" => "Success!", "id" => new_id}.to_json)
      end

      # The counters and defaults the real API fills in for a new record.
      private def seed_discussion(record : JSON::Any, prefix : String) : Nil
        hash = record.as_h
        hash["created_at"] = JSON::Any.new(Time.utc.to_rfc3339)
        hash["updated_at"] = JSON::Any.new(Time.utc.to_rfc3339)
        hash["likes_count"] = JSON::Any.new(0_i64)
        hash["dislikes_count"] = JSON::Any.new(0_i64)
        hash["author"] = JSON.parse(%({"nickname":"maker-one"}))

        case prefix
        when Client::DISCUSSION_THREADS_PATH
          hash["answers_count"] = JSON::Any.new(0_i64)
          hash["comments_count"] = JSON::Any.new(0_i64)
        when Client::DISCUSSION_ANSWERS_PATH
          hash["correct"] = JSON::Any.new(false)
          hash["comments_count"] = JSON::Any.new(0_i64)
        when Client::DISCUSSION_COMMENTS_PATH
          hash["pinned"] = JSON::Any.new(false)
          hash["public"] = JSON::Any.new(true)
          hash["replies"] = JSON.parse("[]")
        end
      end

      private def discussion_update(context : HTTP::Server::Context, path : String, body : String?) : Nil
        base = discussion_base(path)
        return unless base
        prefix, records, fields = base
        id = discussion_id(prefix, path)
        record = records.find { |entry| entry["id"]?.try(&.as_i64?).to_s == id }
        return error context, HTTP::Status::NOT_FOUND, "unknown record" unless record

        data = begin
          JSON.parse(body || "{}")
        rescue JSON::ParseException
          return error(context, HTTP::Status::BAD_REQUEST, "invalid_payload")
        end
        hash = data.as_h?
        return error(context, HTTP::Status::BAD_REQUEST, "invalid_payload") unless hash

        fields.each do |field|
          value = hash[field]?
          record.as_h[field] = value if value
        end
        record.as_h["updated_at"] = JSON::Any.new(Time.utc.to_rfc3339)

        context.response.print({"success" => true, "message" => "Success!"}.to_json)
      end

      private def discussion_vote(context : HTTP::Server::Context, path : String) : Nil
        base = discussion_base(path)
        return unless base
        prefix, records, _fields = base
        parts = path.lchop("#{prefix}/").split('/')
        id = parts[0]
        action = parts[1]?
        record = records.find { |entry| entry["id"]?.try(&.as_i64?).to_s == id }
        return error context, HTTP::Status::NOT_FOUND, "unknown record" unless record

        field = action == "dislike" ? "dislikes_count" : "likes_count"
        count = record[field]?.try(&.as_i64?) || 0_i64
        record.as_h[field] = JSON::Any.new(count + 1)

        context.response.print({"success" => true, "message" => "Success!"}.to_json)
      end

      private def discussion_delete(context : HTTP::Server::Context, path : String) : Nil
        base = discussion_base(path)
        return unless base
        prefix, records, _fields = base
        id = discussion_id(prefix, path)
        records.reject! { |record| record["id"]?.try(&.as_i64?).to_s == id }

        context.response.print({"success" => true, "message" => "Success!"}.to_json)
      end

      private def device_code(context : HTTP::Server::Context) : Nil
        is_schemeless = schemeless_verification_uri? || schemeless? || verification_uri_schemeless? || scheme_less?

        default_uri = "https://app.drukarmy.org.ua/profile/devices"
        default_complete = "https://app.drukarmy.org.ua/profile/devices?user_code=#{USER_CODE}"

        verification_uri = self.verification_uri || (is_schemeless ? default_uri.sub("https://", "") : default_uri)
        verification_uri_complete = self.verification_uri_complete || (is_schemeless ? default_complete.sub("https://", "") : default_complete)

        context.response.print({
          "device_code"               => DEVICE_CODE,
          "user_code"                 => USER_CODE,
          "verification_uri"          => verification_uri,
          "verification_uri_complete" => verification_uri_complete,
          "expires_in"                => 900,
          "interval"                  => interval,
          "message"                   => "Open the link and confirm the code",
        }.to_json)
      end

      private def token(context : HTTP::Server::Context, body : String?) : Nil
        if status = token_failure
          context.response.status = status
          context.response.print(token_failure_body)
          return
        end

        form = URI::Params.parse(body || "")
        grant = form["grant_type"]?

        return refresh(context, form) if grant == "refresh_token"
        return device(context, form) if grant == Client::DEVICE_CODE_GRANT

        oauth_error context, "invalid_grant", "unknown grant type"
      end

      private def device(context : HTTP::Server::Context, form : URI::Params) : Nil
        unless form["device_code"]? == DEVICE_CODE && form["client_id"]? == CLIENT_ID
          return oauth_error context, "invalid_grant", "unknown device code"
        end

        return oauth_error context, "expired_token", "the code expired" if expired?
        return oauth_error context, "access_denied", "the user denied the request" if deny?

        if pending_polls > 0
          self.pending_polls = pending_polls - 1
          return oauth_error context, "authorization_pending", "waiting"
        end

        if slow_down_polls > 0
          self.slow_down_polls = slow_down_polls - 1
          return oauth_error context, "slow_down", "slow down"
        end

        print_tokens context
      end

      private def refresh(context : HTTP::Server::Context, form : URI::Params) : Nil
        unless form["refresh_token"]? == refresh_token && form["client_id"]? == CLIENT_ID
          return oauth_error context, "invalid_grant", "unknown refresh token"
        end

        self.refresh_token = "#{refresh_token}-next"
        rotate_access_token!
        print_tokens context
      end

      private def print_tokens(context : HTTP::Server::Context) : Nil
        context.response.print({
          "access_token"  => access_token,
          "refresh_token" => refresh_token,
          "token_type"    => "Bearer",
          "expires_in"    => 900,
          "scope"         => "user read:requests",
        }.to_json)
      end

      private def oauth_error(context : HTTP::Server::Context, code : String, description : String) : Nil
        context.response.status = HTTP::Status::BAD_REQUEST
        context.response.print({
          "success" => false,
          "error"   => {"code" => code, "message" => description},
        }.to_json)
      end

      private def error(context : HTTP::Server::Context, status : HTTP::Status, message : String) : Nil
        context.response.status = status
        context.response.print({
          "success" => false,
          "error"   => {"code" => message, "message" => message},
        }.to_json)
      end
    end
  end
end
