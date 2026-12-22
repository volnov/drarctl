require "option_parser"

require "../../list_command"

module Drar
  module CLI
    # Lists the account's fulfillment requests one page at a time.
    class FulfillmentRequestsList < ListCommand
      getter resource : String = "fulfillment-requests"
      getter action : String = "list"
      getter summary : String = "List the account's fulfillment requests"

      def examples : Array(String)
        [
          "drarctl fulfillment-requests list",
          "drarctl fulfillment-requests list --state=archived",
          "drarctl fulfillment-requests list --day-start=2024-01-01 --day-finish=2024-01-31",
          "drarctl fulfillment-requests list --request-type=print --limit=10",
          "drarctl fulfillment-requests list --query=Tourniquet --sort=created_at",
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
        records = fetch_pages(options) do |page, per_page|
          options.client.fulfillment_requests(page, per_page, filters)
        end

        records.map do |json|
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

        add filters, "request_id", optional_positive(options, "request-id").try(&.to_s)
        add filters, "product_code", text(options, "product-code")
        add filters, "request_type", choice(options, "request-type", REQUEST_TYPES)

        filters
      end
    end

    register FulfillmentRequestsList.new
  end
end
