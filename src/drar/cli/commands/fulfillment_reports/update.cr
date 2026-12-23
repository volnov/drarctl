require "../../command"
require "./records"

module Drar
  module CLI
    # Changes the editable fields of one fulfillment report.
    class FulfillmentReportsUpdate < Command
      getter resource : String = "fulfillment-reports"
      getter action : String = "update"
      getter summary : String = "Update a fulfillment report"
      getter arity : Arity = Arity::One
      getter usage_arguments : String = "<id>"

      QUANTITY_MAX = 100000
      COMMENT_MAX  =   2000

      SHIPPING_METHODS = %w[
        unknown np datn personal meest ukrposhta globalpost dhl dpd fedex ups in_post
      ]

      TTN_PATTERN = /\A[a-zA-Z0-9_+()@,. \- \p{Cyrillic}]*\z/

      # What a 404 from the update endpoint can mean: the API hides a record
      # that is not the account's and a token without the write scope.
      NOT_FOUND_HINT = "hint: the API answers 404 when the fulfillment report is missing or belongs to " \
                       "another account, or when the session lacks the manage:requests scope; " \
                       "check 'drarctl auth me' and run 'drarctl auth login' to sign in again"

      # The JSON field each flag sets, in request order.
      FIELDS = [
        {"ttn", "ttn"},
        {"shipping_method", "shipping-method"},
        {"quantity_sent", "quantity"},
        {"fulfillment_request_comment", "comment"},
      ]

      FIELD_FLAGS = FIELDS.to_h

      def examples : Array(String)
        [
          "drarctl fulfillment-reports update 20 --ttn=20450000000001",
          "drarctl fulfillment-reports update 20 --ttn=20450000000001 --shipping-method=np",
          %(drarctl fulfillment-reports update 20 --quantity=5 --comment="Looks good"),
        ]
      end

      def field_flag(field : String) : String?
        FIELD_FLAGS[field]?
      end

      def setup(parser : OptionParser, flags : Flags) : Nil
        flags.on parser, "--ttn=TEXT", "Tracking number"
        flags.on parser, "--shipping-method=METHOD", "Shipping method (#{SHIPPING_METHODS.join(", ")})"
        flags.on parser, "--quantity=N", "Quantity sent, 1 to #{QUANTITY_MAX}"
        flags.on parser, "--comment=TEXT", "Comment (max #{COMMENT_MAX} characters)"
      end

      def run(options : Options, output : IO) : Int32
        id = id_argument(options)
        fields = update_fields(options)
        raise UsageError.new("fulfillment-reports update needs at least one field") if fields.empty?

        json = explain_not_found(NOT_FOUND_HINT) { options.client.update_fulfillment_report(id, fields) }

        FulfillmentReportRecords.single(options.formatter, output, json)

        EXIT_SUCCESS
      end

      # The flags that were passed, keyed by API field, refusing empty and
      # invalid values.
      private def update_fields(options : Options) : Hash(String, String | Int32 | Int64)
        fields = {} of String => String | Int32 | Int64
        if options.flags.set?("ttn")
          fields["ttn"] = ttn(options)
        end
        if options.flags.set?("shipping-method")
          fields["shipping_method"] = shipping_method(options)
        end
        if options.flags.set?("quantity")
          fields["quantity_sent"] = quantity(options)
        end
        if options.flags.set?("comment")
          fields["fulfillment_request_comment"] = comment(options)
        end
        fields
      end

      private def ttn(options : Options) : String
        text = value(options, "ttn")
        raise UsageError.new("--ttn is not valid") unless text.matches?(TTN_PATTERN)

        text
      end

      private def shipping_method(options : Options) : String
        text = value(options, "shipping-method")
        unless SHIPPING_METHODS.includes?(text)
          raise UsageError.new("--shipping-method must be one of #{SHIPPING_METHODS.join(", ")}")
        end

        text
      end

      private def quantity(options : Options) : Int32
        number = value(options, "quantity").to_i64?
        raise UsageError.new("--quantity needs a positive number") unless number && number > 0

        if number > QUANTITY_MAX
          raise UsageError.new("--quantity must be at most #{QUANTITY_MAX}")
        end

        number.to_i32
      end

      private def comment(options : Options) : String
        text = value(options, "comment")
        if text.size > COMMENT_MAX
          raise UsageError.new("--comment is too long (maximum #{COMMENT_MAX} characters)")
        end

        text
      end

      private def value(options : Options, name : String) : String
        text = options.flags[name].to_s
        raise UsageError.new("--#{name} needs a value") if text.empty?

        text
      end
    end

    register FulfillmentReportsUpdate.new
  end
end
