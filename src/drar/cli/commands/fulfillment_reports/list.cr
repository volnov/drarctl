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
          "drarctl fulfillment-reports list --fulfillment-request-id=10",
          "drarctl fulfillment-reports list --day-start=2024-01-01 --day-finish=2024-01-31",
          "drarctl fulfillment-reports list --query=TTN123",
        ]
      end

      def web_path(options : Options) : String
        "/my-tasks/fulfillment-reports"
      end

      # `GET /api/fulfillment_reports` inherits a maximum of 100 per page.
      def max_limit : Int32?
        MAX_PAGE_SIZE
      end

      def validate(options : Options) : Nil
        page_size(options)
        filters(options)
      end

      def setup(parser : OptionParser, flags : Flags) : Nil
        setup_limit parser, flags
        setup_output parser, flags
        setup_search parser, flags
        setup_dates parser, flags
        flags.on parser, "--fulfillment-request-id=ID", "Related fulfillment request id"
      end

      def records_for(options : Options) : Array(Record)
        filters = filters(options)
        request_id = fulfillment_request_id(options)
        records = if request_id
                    filtered_reports(options, filters, request_id)
                  else
                    fetch_pages(options) do |page, per_page|
                      options.client.fulfillment_reports(page, per_page, filters)
                    end
                  end

        if request_id
          remember_total(records.size)
          records = records.first(page_size(options))
        end

        records.map do |json|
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

        add_search filters, options
        # The endpoint declares `day_finish`, but its date-range helper reads
        # `day_end` (the name the API's own specs pass). Send both so the
        # filter keeps working whichever name the API settles on.
        add_dates filters, options, day_finish: true
        add filters, "fulfillment_request_id", fulfillment_request_id(options)

        filters
      end

      private def fulfillment_request_id(options : Options) : String?
        optional_id(options, "fulfillment-request-id").try(&.to_s)
      end

      private def filtered_reports(
        options : Options,
        filters : Hash(String, String),
        id : String,
      ) : Array(JSON::Any)
        records = fetch_pages(options, all: true) do |page, per_page|
          options.client.fulfillment_reports(page, per_page, filters)
        end
        records.select { |json| related_report?(json, id) }
      end

      # Whether *json* belongs to the fulfillment request *id* through its
      # top-level id or nested reference.
      private def related_report?(json : JSON::Any, id : String) : Bool
        if request_id = Fields.text_field(json, "fulfillment_request_id")
          return request_id == id
        end
        nested = Fields.node(json, "fulfillment_request")
        if nested
          nested_id = Fields.text_field(nested, "id")
          return nested_id == id if nested_id
        end

        false
      end
    end

    register FulfillmentReportsList.new
  end
end
