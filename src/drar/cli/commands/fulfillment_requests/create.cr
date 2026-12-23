require "../../command"
require "./records"

module Drar
  module CLI
    # Creates a fulfillment request from an existing request.
    class FulfillmentRequestsCreate < Command
      getter resource : String = "fulfillment-requests"
      getter action : String = "create"
      getter summary : String = "Create a fulfillment request"

      # The API field each canonical flag sets, in request order.
      FIELD_FLAGS = {
        "request_id"        => "request-id",
        "reserved_quantity" => "reserved",
        "time_to_print"     => "time-to-print",
        "printer_id"        => "printer-id",
      }

      # The largest reserved quantity the API accepts in one request.
      MAX_RESERVED_QUANTITY = 100_000

      # What a 404 from the create endpoint can mean: the API hides a request
      # that is not available to the account and a token without the write scope.
      NOT_FOUND_HINT = "hint: the API answers 404 when the request is missing or not available to " \
                       "this account, or when the session lacks the manage:requests scope; " \
                       "run 'drarctl auth login' to sign in again"

      def field_flag(field : String) : String?
        FIELD_FLAGS[field]?
      end

      def examples : Array(String)
        [
          "drarctl fulfillment-requests create --request-id=1 --reserved=5",
          "drarctl fulfillment-requests create --request-id=1 --reserved=5 --time-to-print=90 --printer-id=7",
        ]
      end

      def setup(parser : OptionParser, flags : Flags) : Nil
        flags.on parser, "--request-id=ID", "Request id to create the fulfillment request from (required)"
        flags.on parser, "--reserved=N", "Reserved quantity from 1 to #{MAX_RESERVED_QUANTITY} (required)"
        flags.on parser, "--time-to-print=N", "Duration in minutes of printing a single test object (non-negative integer)"
        flags.on parser, "--printer-id=ID", "Printer id used for the test object (positive integer)"
      end

      def run(options : Options, output : IO) : Int32
        request = if options.flags.set?("request-id")
                    {"request-id", flag_value(options, "request-id")}
                  end
        quantity = if options.flags.set?("reserved")
                     {"reserved", flag_value(options, "reserved")}
                   end
        fields = create_fields(request, quantity, options)

        json = create(options.client, fields)
        options.formatter.single output, FulfillmentRequestRecords.record(json)

        EXIT_SUCCESS
      end

      # Sends the create, explaining a 404: a bare "Not Found" hides both a
      # request the account cannot take and a token without manage:requests.
      private def create(client : Client, fields : Hash(String, String | Int32 | Int64)) : JSON::Any
        client.create_fulfillment_request(fields)
      rescue ex : ClientError
        raise ex unless ex.response.try(&.status.not_found?)

        raise ClientError.new(
          "#{ex.message}\n#{NOT_FOUND_HINT}",
          cause: ex,
          response: ex.response,
          field_errors: ex.field_errors,
        )
      end

      private def create_fields(
        request : {String, String}?,
        quantity : {String, String}?,
        options : Options,
      ) : Hash(String, String | Int32 | Int64)
        missing = [] of String
        missing << "--request-id" unless request
        missing << "--reserved" unless quantity
        raise UsageError.new("fulfillment-requests create needs #{missing.join(", ")}") unless missing.empty?

        if request && quantity
          fields = {} of String => String | Int32 | Int64
          fields["request_id"] = positive_request_id(request)
          fields["reserved_quantity"] = reserved_quantity(quantity)
          if options.flags.set?("time-to-print")
            fields["time_to_print"] = time_to_print(options)
          end
          if options.flags.set?("printer-id")
            fields["printer_id"] = positive_printer(options)
          end
          return fields
        end

        raise UsageError.new("fulfillment-requests create needs --request-id, --reserved")
      end

      private def flag_value(options : Options, name : String) : String
        text = options.flags[name].to_s
        raise UsageError.new("--#{name} needs a value") if text.empty?

        text
      end

      private def positive_request_id(entry : {String, String}) : Int64
        flag, raw = entry
        number = raw.to_i64?
        raise UsageError.new("--#{flag} needs a positive number") unless number && number > 0

        number
      end

      private def reserved_quantity(entry : {String, String}) : Int32
        flag, raw = entry
        number = raw.to_i32?
        raise UsageError.new("--#{flag} needs a positive number") unless number && number > 0
        if number > MAX_RESERVED_QUANTITY
          raise UsageError.new("--#{flag} must be at most #{MAX_RESERVED_QUANTITY}")
        end

        number
      end

      private def time_to_print(options : Options) : Int32
        raw = flag_value(options, "time-to-print")
        number = raw.to_i32?
        raise UsageError.new("--time-to-print needs a non-negative number") unless number && number >= 0

        number
      end

      private def positive_printer(options : Options) : Int64
        raw = flag_value(options, "printer-id")
        number = raw.to_i64?
        raise UsageError.new("--printer-id needs a positive number") unless number && number > 0

        number
      end
    end

    register FulfillmentRequestsCreate.new
  end
end
