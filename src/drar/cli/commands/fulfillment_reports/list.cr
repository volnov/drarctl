require "option_parser"

require "../../list_command"

module Drar
  module CLI
    # Lists the account's fulfillment reports one page at a time.
    class FulfillmentReportsList < ListCommand
      getter resource : String = "fulfillment-reports"
      getter action : String = "list"
      getter summary : String = "List the account's fulfillment reports"

      def examples : Array(String)
        [
          "drarctl fulfillment-reports list",
          "drarctl fulfillment-reports list --day-start=2024-01-01 --day-finish=2024-01-31",
          "drarctl fulfillment-reports list --query=TTN123",
        ]
      end

      def web_path(options : Options) : String
        "/my-tasks/fulfillment-reports"
      end

      # `FulfillmentReportSearch` inherits a maximum of 100 per page.
      def max_limit : Int32?
        100
      end

      def validate(options : Options) : Nil
        page_number(options)
        page_size(options)
        filters(options)
      end

      def setup(parser : OptionParser, flags : Flags) : Nil
        setup_pagination parser, flags
        setup_output parser, flags

        flags.on parser, "--query=TEXT", "Search query (TTN)"
        flags.on parser, "-S TEXT", "--search=TEXT", "Alias for --query", name: "search"
        flags.on parser, "--sort=SORT", "Sort order the API understands (default id asc)"
        flags.on parser, "--day-start=DATE", "Start date, YYYY-MM-DD"
        flags.on parser, "--day-finish=DATE", "End date, YYYY-MM-DD"
      end

      def records_for(options : Options) : Array(Record)
        page = options.client.fulfillment_reports(page_number(options), page_size(options), filters(options))
        remember_total(page.total_count)

        page.records.map do |json|
          Record{
            "id"              => Fields.value(json, "id"),
            "request"         => Fields.value(json, "request", "id"),
            "quantity_sent"   => Fields.value(json, "quantity_sent"),
            "ttn"             => Fields.value(json, "ttn"),
            "shipping_method" => Fields.value(json, "shipping_method"),
            "created_at"      => Fields.value(json, "created_at"),
          }
        end
      end

      # The API parameters the flags name, in a stable order.
      private def filters(options : Options) : Hash(String, String)
        filters = Hash(String, String).new

        add filters, "query", aliased(options, "query", "search")
        add filters, "sort", text(options, "sort")
        add filters, "day_start", date(options, "day-start")
        # The endpoint declares `day_finish`, but its date-range helper reads
        # `day_end` (the name the API's own specs pass). Send both so the
        # filter keeps working whichever name the API settles on.
        finish = date(options, "day-finish")
        add filters, "day_end", finish
        add filters, "day_finish", finish

        filters
      end
    end

    register FulfillmentReportsList.new
  end
end
