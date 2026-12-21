require "big"
require "http/server"
require "json"
require "socket"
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

      @server : HTTP::Server
      @address : Socket::IPAddress?

      def initialize
        @access_token = "fake-access-token"
        @refresh_token = "fake-refresh-token"
        @request_records = [
          JSON.parse(%({"id": 1, "type": "print", "state": "confirmed", "quantity": 10, "product": {"name_uk": "Tourniquet"}, "product_print_specs": [{"id": 101, "name_uk": "Tourniquet", "quantity": 4}, {"id": 102, "name_en": "Patch", "quantity": 6}], "created_at": "2026-11-30T10:00:00Z"})),
          JSON.parse(%({"id": 2, "type": "print", "state": "reserved", "quantity": 5, "product": {"name_uk": "Patch"}, "created_at": "2026-11-30T11:00:00Z"})),
        ]
        @request_print_spec_records = Hash(String, Array(JSON::Any)).new
        @printer_manufacturer_records = [
          JSON.parse(%({"id": 1, "name": "Prusa"})),
          JSON.parse(%({"id": 2, "name": "Elegoo"})),
        ]
        @printer_model_records = [
          JSON.parse(%({"id": 10, "name": "MK4", "printer_type": "FDM", "x_size": 250, "y_size": 210, "z_size": 220})),
        ]
        @printer_records = [
          JSON.parse(%({"id": 7, "name": "Prusa MK4", "custom_name": "Workshop", "x_size": 250, "y_size": 210, "z_size": 220, "printer_type": 0, "status": "working", "moderation_state": "not_required", "image_url": null, "printer_model_id": 3, "printer_model": {"id": 3, "name": "MK4"}, "printer_manufacturer": {"id": 1, "name": "Prusa"}, "filament_size": {"id": 1, "name": "1.75"}})),
          JSON.parse(%({"id": 9, "name": "Elegoo Mars", "custom_name": "", "x_size": 120, "y_size": 68, "z_size": 150, "printer_type": 1, "status": "maintenance", "moderation_state": "pending", "image_url": null, "printer_model_id": null, "printer_model": {}, "printer_manufacturer": {}, "filament_size": {}})),
        ]
        @fulfillment_request_records = [
          JSON.parse(%({"id": 10, "state": "approved", "request": {"id": 1, "product": {"name_uk": "Tourniquet"}, "product_variant": {"sku": "MEGA", "slug": "Standard", "options": [{"variant": "Type", "variant_uk": "Тип", "variant_en": "Type", "value": "Standard", "value_uk": "Стандарт", "value_en": "Standard"}]}}, "reserved": 4, "printed": 2, "shipped": 1, "created_at": "2026-11-30T10:00:00Z", "updated_at": "2026-11-30T10:00:00Z"})),
        ]
        @fulfillment_report_records = [
          JSON.parse(%({"id": 20, "request": {"id": 1}, "quantity_sent": 2, "ttn": "20450000000000", "shipping_method": "np", "created_at": "2026-11-30T12:00:00Z"})),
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

        route context, request, body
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
          authorized context, request do
            case request.method
            when "GET"
              read context, request
            when "POST"
              if path == Client::USER_PRINTERS_PATH
                create_printer context, body
              else
                error context, HTTP::Status::NOT_FOUND, "unknown endpoint"
              end
            when "PUT"
              if path.starts_with?("#{Client::USER_PRINTERS_PATH}/status/")
                printer_status context, path, body
              elsif path.starts_with?("#{Client::USER_PRINTERS_PATH}/")
                update_printer context, path, body
              else
                error context, HTTP::Status::NOT_FOUND, "unknown endpoint"
              end
            when "DELETE"
              if path.starts_with?("#{Client::USER_PRINTERS_PATH}/")
                delete_printer context, path
              else
                error context, HTTP::Status::NOT_FOUND, "unknown endpoint"
              end
            else
              error context, HTTP::Status::NOT_FOUND, "unknown endpoint"
            end
          end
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

        if path == Client::ME_PATH
          me context
        elsif path == Client::REQUESTS_PATH
          list context, request, request_records
        elsif path.ends_with?("/print_specs") && path.starts_with?("#{Client::REQUESTS_PATH}/")
          request_print_specs context, path
        else
          read_catalog context, request, path
        end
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
        if path.starts_with?("#{Client::PRINTER_MANUFACTURERS_PATH}/") && path.ends_with?("/models")
          context.response.print(printer_model_records.to_json)
        elsif path == Client::PRINTER_MANUFACTURERS_PATH
          context.response.print(printer_manufacturer_records.to_json)
        elsif path == Client::USER_PRINTERS_PATH
          list context, request, sorted_printer_records(request)
        else
          read_account context, request, path
        end
      end

      private def read_account(context : HTTP::Server::Context, request : HTTP::Request, path : String) : Nil
        case
        when path.starts_with?("#{Client::REQUESTS_PATH}/")
          find context, path, Client::REQUESTS_PATH, request_records
        when path == Client::FULFILLMENT_REQUESTS_PATH
          list context, request, fulfillment_request_records
        when path.starts_with?("#{Client::FULFILLMENT_REQUESTS_PATH}/")
          find context, path, Client::FULFILLMENT_REQUESTS_PATH, fulfillment_request_records
        when path == Client::FULFILLMENT_REPORTS_PATH
          list context, request, fulfillment_report_records
        when path.starts_with?("#{Client::FULFILLMENT_REPORTS_PATH}/")
          find context, path, Client::FULFILLMENT_REPORTS_PATH, fulfillment_report_records
        else
          error context, HTTP::Status::NOT_FOUND, "unknown endpoint"
        end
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

      # The printer records in the order a Marten `sort` parameter asks for.
      # Other list endpoints ignore `sort`, as the real API does.
      private def sorted_printer_records(request : HTTP::Request) : Array(JSON::Any)
        sort = URI::Params.parse(request.query || "")["sort"]?
        return printer_records unless sort

        sort_records(printer_records, sort)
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
          record = request_records.find { |entry| entry["id"]?.try(&.as_i?).to_s == id }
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
        record = records.find { |entry| entry["id"]?.try(&.as_i?).to_s == id }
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

        errors = create_printer_errors(data)
        return invalid(context, errors) unless errors.empty?

        hash = data.as_h
        new_id = (printer_records.max_of? { |r| r["id"]?.try(&.as_i?) || 0 } || 0) + 1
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

      # The fields `POST /api/user_printers` accepts.
      PRINTER_CREATE_FIELDS = %w[
        name custom_name x_size y_size z_size printer_type
        printer_manufacturer_id printer_model_id filament_size_id image_url
      ]

      # The validations the API runs before it creates a printer.
      private def create_printer_errors(data : JSON::Any) : Hash(String, Array(Tuple(String, String)))
        hash = data.as_h
        errors = Hash(String, Array(Tuple(String, String))).new

        add_printer_string_error(errors, hash, "name", required: true)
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

        add_printer_error(errors, "printer_type", "invalid", "This field is not valid.")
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
          add_printer_error(errors, field, "null", "This field cannot be null.") if required
          return
        end

        text = value.as_s?
        if text.nil?
          add_printer_error(errors, field, "invalid", "This field is not valid.")
        elsif text.empty? && required
          add_printer_error(errors, field, "blank", "This field cannot be blank.")
        elsif text.size > 255
          add_printer_error(errors, field, "too_long", "is too long (maximum is 255 characters)")
        end
      end

      private def add_printer_required_error(
        errors : Hash(String, Array(Tuple(String, String))),
        hash : Hash(String, JSON::Any),
        field : String,
      ) : Nil
        value = hash[field]?
        if value.nil? || value.raw.nil?
          add_printer_error(errors, field, "null", "This field cannot be null.")
        elsif value.as_i64?.nil?
          add_printer_error(errors, field, "invalid", "This field is not valid.")
        end
      end

      private def add_printer_error(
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

      private def update_printer(context : HTTP::Server::Context, path : String, body : String?) : Nil
        id = path.lchop("#{Client::USER_PRINTERS_PATH}/")
        data = JSON.parse(body || "{}")
        record = printer_records.find { |entry| entry["id"]?.try(&.as_i?).to_s == id }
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
        record = printer_records.find { |entry| entry["id"]?.try(&.as_i?).to_s == id }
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
        printer_records.reject! { |r| r["id"]?.try(&.as_i?).to_s == id }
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
