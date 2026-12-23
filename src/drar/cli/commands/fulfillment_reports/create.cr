require "../../command"
require "./records"

module Drar
  module CLI
    # Creates a fulfillment report for a fulfillment request.
    class FulfillmentReportsCreate < Command
      getter resource : String = "fulfillment-reports"
      getter action : String = "create"
      getter summary : String = "Create a fulfillment report"

      QUANTITY_MAX = 100000
      COMMENT_MAX  =   2000

      # What a 404 from the create endpoint can mean: the API hides a
      # fulfillment request that is not available to the account and a token
      # without the write scope.
      NOT_FOUND_HINT = "hint: the API answers 404 when the fulfillment request is missing or not available to " \
                       "this account, or when the session lacks the manage:requests scope; " \
                       "run 'drarctl auth login' to sign in again"

      def examples : Array(String)
        [
          "drarctl fulfillment-reports create --fulfillment-request-id=10 --quantity=5",
          %(drarctl fulfillment-reports create --fulfillment-request-id=10 --quantity=5 --comment="Looks good"),
        ]
      end

      def setup(parser : OptionParser, flags : Flags) : Nil
        flags.on parser, "--fulfillment-request-id=ID", "Fulfillment request id (required)"
        flags.on parser, "--quantity=N", "Quantity sent, 1 to #{QUANTITY_MAX} (required)"
        flags.on parser, "--comment=TEXT", "Comment (max #{COMMENT_MAX} characters)"
      end

      def field_flag(field : String) : String?
        case field
        when "fulfillment_request_id"      then "fulfillment-request-id"
        when "quantity_sent"               then "quantity"
        when "fulfillment_request_comment" then "comment"
        end
      end

      def run(options : Options, output : IO) : Int32
        fields = create_fields(options)
        json = explain_not_found(NOT_FOUND_HINT) { options.client.create_fulfillment_report(fields) }

        FulfillmentReportRecords.single(options.formatter, output, json)

        EXIT_SUCCESS
      end

      private def create_fields(options : Options) : Hash(String, String | Int32 | Int64)
        fields = {} of String => String | Int32 | Int64
        add_required(fields, options)
        add_optional(fields, options)
        fields
      end

      private def add_required(fields : Hash(String, String | Int32 | Int64), options : Options) : Nil
        missing = [] of String
        missing << "--fulfillment-request-id" unless options.flags.set?("fulfillment-request-id")
        missing << "--quantity" unless options.flags.set?("quantity")
        raise UsageError.new("#{resource} #{action} needs #{missing.join(", ")}") unless missing.empty?

        request = flag_value(options, "fulfillment-request-id")
        fields["fulfillment_request_id"] = positive(request, "fulfillment-request-id")
        fields["quantity_sent"] = quantity(flag_value(options, "quantity"))
      end

      private def add_optional(fields : Hash(String, String | Int32 | Int64), options : Options) : Nil
        if options.flags.set?("comment")
          comment = flag_value(options, "comment")
          if comment.size > COMMENT_MAX
            raise UsageError.new("--comment is too long (maximum #{COMMENT_MAX} characters)")
          end
          fields["fulfillment_request_comment"] = comment
        end
      end

      private def flag_value(options : Options, name : String) : String
        text = options.flags[name].to_s
        raise UsageError.new("--#{name} needs a value") if text.empty?

        text
      end

      private def positive(text : String, name : String) : Int64
        number = text.to_i64?
        raise UsageError.new("--#{name} needs a positive number") unless number && number > 0

        number
      end

      private def quantity(text : String) : Int32
        number = text.to_i64?
        raise UsageError.new("--quantity needs a positive number") unless number && number > 0

        if number > QUANTITY_MAX
          raise UsageError.new("--quantity must be at most #{QUANTITY_MAX}")
        end

        number.to_i32
      end
    end

    register FulfillmentReportsCreate.new
  end
end
