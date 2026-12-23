require "../../command"
require "./records"

module Drar
  module CLI
    # Changes the editable fields of one fulfillment request.
    class FulfillmentRequestsUpdate < Command
      getter resource : String = "fulfillment-requests"
      getter action : String = "update"
      getter summary : String = "Update a fulfillment request"
      getter arity : Arity = Arity::One
      getter usage_arguments : String = "<id>"

      # The JSON field each flag sets, in request order.
      FIELDS = [
        {"reserved", "reserved"},
        {"printed", "printed"},
        {"archived", "archived"},
        {"time_to_print", "time-to-print"},
        {"printer_model_id", "printer-model-id"},
        {"touch", "touch"},
        {"quality_check_comment", "quality-check-comment"},
      ]

      # Maps a server field error back to the flag that sets it, including the
      # model column names the API may use.
      FIELD_FLAGS = FIELDS.to_h.merge({
        "reserved_quantity"   => "reserved",
        "fullfilled_quantity" => "printed",
        "printer_id"          => "printer-model-id",
      })

      def examples : Array(String)
        [
          "drarctl fulfillment-requests update 10 --reserved=5 --printed=2",
          "drarctl fulfillment-requests update 10 --archived",
          %(drarctl fulfillment-requests update 10 --quality-check-comment="Looks good"),
        ]
      end

      def field_flag(field : String) : String?
        FIELD_FLAGS[field]?
      end

      def setup(parser : OptionParser, flags : Flags) : Nil
        flags.on parser, "--reserved=N", "Reserved quantity (non-negative integer)"
        flags.on parser, "--printed=N", "Printed quantity (non-negative integer)"
        flags.on parser, "--archived [=BOOL]", "Archive the fulfillment request (true when passed alone)"
        flags.on parser, "--time-to-print=N", "Duration in minutes of printing a single test object (non-negative integer)"
        flags.on parser, "--printer-model-id=ID", "Printer model id used for the test object (positive integer)"
        flags.on parser, "--touch [=BOOL]", "Update the request even when nothing changed (true when passed alone)"
        flags.on parser, "--quality-check-comment=TEXT", "Pressman comment on the quality check (max 2000 characters)"
      end

      # What a 404 from the update endpoint can mean: the API hides a record
      # that is not the account's and a token without the write scope.
      NOT_FOUND_HINT = "hint: the API answers 404 when the fulfillment request is missing or belongs to " \
                       "another account, or when the session lacks the manage:requests scope; " \
                       "check 'drarctl auth me' and run 'drarctl auth login' to sign in again"

      def run(options : Options, output : IO) : Int32
        id = id_argument(options)
        fields = update_fields(options)
        raise UsageError.new("fulfillment-requests update needs at least one field") if fields.empty?

        json = update(options.client, id, fields)
        options.formatter.single output, FulfillmentRequestRecords.record(json)

        EXIT_SUCCESS
      end

      # Sends the update, explaining a 404: a bare "Not Found" hides both a
      # record the account cannot see and a token without manage:requests.
      private def update(client : Client, id : String, fields : Hash(String, String | Int32 | Int64 | Bool)) : JSON::Any
        client.update_fulfillment_request(id, fields)
      rescue ex : ClientError
        raise ex unless ex.response.try(&.status.not_found?)

        raise ClientError.new(
          "#{ex.message}\n#{NOT_FOUND_HINT}",
          cause: ex,
          response: ex.response,
          field_errors: ex.field_errors,
        )
      end

      # The flags that were passed, keyed by API field, refusing empty and
      # invalid values.
      private def update_fields(options : Options) : Hash(String, String | Int32 | Int64 | Bool)
        fields = {} of String => String | Int32 | Int64 | Bool
        if options.flags.set?("reserved")
          fields["reserved"] = non_negative(options, "reserved")
        end
        if options.flags.set?("printed")
          fields["printed"] = non_negative(options, "printed")
        end
        archived = boolean(options, "archived")
        fields["archived"] = archived unless archived.nil?
        if options.flags.set?("time-to-print")
          fields["time_to_print"] = non_negative(options, "time-to-print")
        end
        if options.flags.set?("printer-model-id")
          fields["printer_model_id"] = positive(options, "printer-model-id")
        end
        touch = boolean(options, "touch")
        fields["touch"] = touch unless touch.nil?
        if options.flags.set?("quality-check-comment")
          fields["quality_check_comment"] = value(options, "quality-check-comment")
        end
        fields
      end

      private def value(options : Options, name : String) : String
        text = options.flags[name].to_s
        raise UsageError.new("--#{name} needs a value") if text.empty?

        text
      end

      private def non_negative(options : Options, name : String) : Int32
        number = value(options, name).to_i32?
        raise UsageError.new("--#{name} needs a non-negative number") unless number && number >= 0

        number
      end

      private def positive(options : Options, name : String) : Int64
        number = value(options, name).to_i64?
        raise UsageError.new("--#{name} needs a positive number") unless number && number > 0

        number
      end

      private def boolean(options : Options, name : String) : Bool?
        text = options.flags[name]
        return if text.nil?
        return true if text.empty? || text == "true"
        return false if text == "false"

        raise UsageError.new("--#{name} must be true or false")
      end
    end

    register FulfillmentRequestsUpdate.new
  end
end
