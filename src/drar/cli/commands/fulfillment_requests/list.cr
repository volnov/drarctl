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
          "drarctl fulfillment-requests list --request-type=print --limit=10",
          "drarctl fulfillment-requests list --query=Tourniquet --sort=created_at",
        ]
      end

      def web_path(options : Options) : String
        "/my-tasks/active"
      end

      # `FulfillmentRequestsSearch` inherits a maximum of 100 per page.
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

        flags.on parser, "--query=TEXT", "Search query"
        flags.on parser, "-S TEXT", "--search=TEXT", "Alias for --query", name: "search"
        flags.on parser, "--sort=SORT", "Sort order the API understands (default id asc)"
        flags.on parser, "--archived [=BOOL]", "Filter by archived (true when passed alone)"
        flags.on parser, "--state=STATE", "Archive state (not the request state): #{ARCHIVE_STATES.join(", ")}"
        flags.on parser, "--request-id=ID", "Related request id"
        flags.on parser, "--product-code=CODE", "Product code"
        flags.on parser, "--request-type=TYPE", "Related request type: #{REQUEST_TYPES.join(" or ")}"
      end

      def records_for(options : Options) : Array(Record)
        page = options.client.fulfillment_requests(page_number(options), page_size(options), filters(options))
        remember_total(page.total_count)

        page.records.map do |json|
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
        add filters, "query", aliased(options, "query", "search")
        add filters, "sort", text(options, "sort")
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
