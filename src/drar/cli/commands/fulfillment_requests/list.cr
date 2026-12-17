require "option_parser"

require "../../command"

module Drar
  module CLI
    # Lists the account's fulfillment requests one page at a time.
    class FulfillmentRequestsList < Command
      getter resource : String = "fulfillment-requests"
      getter action : String = "list"
      getter summary : String = "List the account's fulfillment requests"

      def setup(parser : OptionParser, flags : Flags) : Nil
        flags.on parser, "--page=N", "Page to read (default 1)"
        flags.on parser, "--per-page=N", "Records per page (default 25)"
      end

      def run(options : Options, output : IO) : Int32
        formatter = options.formatter
        page = options.client.fulfillment_requests(page_number(options), page_size(options))

        records = page.records.map do |json|
          Record{
            "id"         => Fields.value(json, "id"),
            "state"      => Fields.value(json, "state"),
            "request"    => Fields.value(json, "request", "id"),
            "product"    => Fields.value(json, "request", "product", "name_uk"),
            "reserved"   => Fields.value(json, "reserved"),
            "printed"    => Fields.value(json, "printed"),
            "shipped"    => Fields.value(json, "shipped"),
            "created_at" => Fields.value(json, "created_at"),
            "updated_at" => Fields.value(json, "updated_at"),
          }
        end

        formatter.list output, records

        EXIT_SUCCESS
      end
    end

    register FulfillmentRequestsList.new
  end
end
