require "option_parser"

require "../../list_command"

module Drar
  module CLI
    # Lists the account's fulfillment requests one page at a time.
    class FulfillmentRequestsList < ListCommand
      getter resource : String = "fulfillment-requests"
      getter action : String = "list"
      getter summary : String = "List the account's fulfillment requests"

      # The API column each display sort field maps to.
      SORT_FIELDS = {
        "request"  => "request_id",
        "reserved" => "reserved_quantity",
        "printed"  => "fullfilled_quantity",
        "shipped"  => "total_shipped",
      }

      # The display field each API sort column maps back to for local sorting.
      LOCAL_SORT_FIELDS = {
        "request_id"          => "request",
        "reserved_quantity"   => "reserved",
        "fullfilled_quantity" => "printed",
        "fulfilled_quantity"  => "printed",
        "total_shipped"       => "shipped",
      }

      def examples : Array(String)
        [
          "drarctl fulfillment-requests list",
          "drarctl fulfillment-requests list --state=archived",
          "drarctl fulfillment-requests list --day-start=2024-01-01 --day-finish=2024-01-31",
          "drarctl fulfillment-requests list --request-type=print --limit=10",
          "drarctl fulfillment-requests list --query=Tourniquet --sort=-created_at",
        ]
      end

      def web_path(options : Options) : String
        "/my-tasks/active"
      end

      # `GET /api/fulfillment_requests` inherits a maximum of 100 per page.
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

        flags.on parser, "--archived [=BOOL]", "Filter by archived (true when passed alone)"
        flags.on parser, "--state=STATE", "Archive state (not the request state): #{ARCHIVE_STATES.join(", ")}"
        flags.on parser, "--request-id=ID", "Related request id"
        flags.on parser, "--product-code=CODE", "Product code"
        flags.on parser, "--request-type=TYPE", "Related request type: #{REQUEST_TYPES.join(" or ")}"
      end

      def records_for(options : Options) : Array(Record)
        filters = filters(options)
        sorting = options.flags.set?("sort")
        records = fetch_pages(options, all: sorting) do |page, per_page|
          options.client.fulfillment_requests(page, per_page, filters)
        end

        rows = records.map do |json|
          Record{
            "id"         => Fields.value(json, "id"),
            "state"      => Fields.value(json, "state"),
            "request"    => Fields.value(json, "request", "id"),
            "product"    => Fields.node(json, "request", "product").try { |product| Fields.product_name(product) },
            "reserved"   => Fields.value(json, "reserved"),
            "printed"    => Fields.value(json, "printed"),
            "shipped"    => Fields.value(json, "shipped"),
            "created_at" => Fields.value(json, "created_at"),
            "updated_at" => Fields.value(json, "updated_at"),
          }
        end
        return rows unless sorting

        sort_records(rows, options).first(page_size(options))
      end

      # The API sorts with its own column names; the records show friendlier ones.
      def sort_field_name(field : String) : String
        SORT_FIELDS[field]? || field
      end

      # The display field an API column name orders locally.
      def local_sort_field(field : String) : String
        LOCAL_SORT_FIELDS[field]? || field
      end

      # The API parameters the flags name, in a stable order. `--state` is the
      # friendly spelling of the API's `archived` boolean.
      private def filters(options : Options) : Hash(String, String)
        filters = Hash(String, String).new
        add_search filters, options
        add_dates filters, options
        archived = boolean(options, "archived")
        state = choice(options, "state", ARCHIVE_STATES)

        if state && !archived.nil?
          raise UsageError.new("--state and --archived are the same filter; pass only one")
        end

        if state
          case state
          when "archived" then filters["archived"] = "true"
          when "active"   then filters["archived"] = "false"
          end
        else
          add filters, "archived", archived
        end

        add filters, "request_id", optional_id(options, "request-id").try(&.to_s)
        add filters, "product_code", text(options, "product-code")
        add filters, "request_type", choice(options, "request-type", REQUEST_TYPES)

        filters
      end
    end

    register FulfillmentRequestsList.new
  end
end
