require "option_parser"

require "../../command"

module Drar
  module CLI
    # Lists the requests one page at a time.
    class RequestsList < Command
      getter resource : String = "requests"
      getter action : String = "list"
      getter summary : String = "List the requests available to the account"

      def setup(parser : OptionParser, flags : Flags) : Nil
        flags.on parser, "--page=N", "Page to read (default 1)"
        flags.on parser, "--per-page=N", "Records per page (default 25)"
      end

      def run(options : Options, output : IO) : Int32
        formatter = options.formatter
        page = options.client.requests(page_number(options), page_size(options))

        records = page.records.map do |json|
          Record{
            "id"         => Fields.value(json, "id"),
            "type"       => Fields.value(json, "type"),
            "state"      => Fields.value(json, "state"),
            "quantity"   => Fields.value(json, "quantity"),
            "product"    => Fields.value(json, "product", "name_uk") || Fields.value(json, "product", "name"),
            "created_at" => Fields.value(json, "created_at"),
          }
        end

        formatter.list output, records

        EXIT_SUCCESS
      end
    end

    register RequestsList.new
  end
end
