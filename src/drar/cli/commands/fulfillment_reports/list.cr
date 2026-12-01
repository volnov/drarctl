require "option_parser"

require "../../command"

module Drar
  module CLI
    # Lists the account's fulfillment reports one page at a time.
    class FulfillmentReportsList < Command
      getter resource : String = "fulfillment-reports"
      getter action : String = "list"
      getter summary : String = "List the account's fulfillment reports"

      def setup(parser : OptionParser, flags : Flags) : Nil
        flags.on parser, "--page=N", "Page to read (default 1)"
        flags.on parser, "--per-page=N", "Records per page (default 25)"
      end

      def run(options : Options, output : IO) : Int32
        formatter = options.formatter
        page = options.client.fulfillment_reports(page_number(options), page_size(options))

        records = page.records.map do |json|
          Record{
            "id"              => Fields.value(json, "id"),
            "request"         => Fields.value(json, "request", "id"),
            "quantity_sent"   => Fields.value(json, "quantity_sent"),
            "ttn"             => Fields.value(json, "ttn"),
            "shipping_method" => Fields.value(json, "shipping_method"),
            "created_at"      => Fields.value(json, "created_at"),
          }
        end

        formatter.list output, records

        EXIT_SUCCESS
      end
    end

    register FulfillmentReportsList.new
  end
end
