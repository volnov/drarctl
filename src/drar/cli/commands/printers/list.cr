require "../../list_command"

module Drar
  module CLI
    # Lists the printers registered on the account one page at a time.
    class PrintersList < ListCommand
      getter resource : String = "printers"
      getter action : String = "list"
      getter summary : String = "List the printers registered on the account"

      def examples : Array(String)
        [
          "drarctl printers list",
          "drarctl printers list --sort=\"name desc\" --limit=10",
          "drarctl printers list --web",
        ]
      end

      def web_path(options : Options) : String
        "/profile/equipment/printers"
      end

      # What the API calls each printer type, by its number.
      TYPES = {"0" => "FDM", "1" => "SLA"}

      # The API column each display sort field maps to.
      SORT_FIELDS = {
        "id"           => "id",
        "name"         => "name",
        "model"        => "printer_model_id",
        "manufacturer" => "printer_manufacturer_id",
        "type"         => "printer_type",
        "status"       => "status",
      }

      def sortable_fields : Array(String)?
        SORT_FIELDS.keys
      end

      # The API sorts this list.
      def sorts_locally? : Bool
        false
      end

      def sort_field_name(field : String) : String
        SORT_FIELDS[field]? || field
      end

      def validate(options : Options) : Nil
        page_number(options)
        page_size(options)
        choice(options, "status", PRINTER_STATUSES)
        choice(options, "type", PRINTER_TYPES)
        text(options, "manufacturer")
      end

      def setup(parser : OptionParser, flags : Flags) : Nil
        setup_pagination parser, flags
        setup_output parser, flags
        setup_search parser, flags
        flags.on parser, "--status=STATUS", "Filter by status (#{PRINTER_STATUSES.join(", ")})"
        flags.on parser, "--type=TYPE", "Filter by printer type (#{PRINTER_TYPES.join(" or ")})"
        flags.on parser, "--manufacturer=NAME", "Filter by manufacturer name"
      end

      def records_for(options : Options) : Array(Record)
        filters = Hash(String, String).new
        add filters, "sort", marten_sort(options)

        local = local_filters?(options)
        raw = if local
                fetch_all_pages { |page, per_page| options.client.printers(page, per_page, filters) }
              else
                fetch_pages(options) { |page, per_page| options.client.printers(page, per_page, filters) }
              end
        records = filter_records(raw.map { |json| record(json) }, options)
        records = narrow(records, options)
        return records unless local

        remember_total(records.size)
        page_slice(records, options)
      end

      private def record(json : JSON::Any) : Record
        size = [Fields.value(json, "x_size"), Fields.value(json, "y_size"), Fields.value(json, "z_size")].compact
        Record{
          "id"           => Fields.value(json, "id"),
          "name"         => name(json),
          "model"        => Fields.value(json, "printer_model", "name") || "Other",
          "manufacturer" => Fields.value(json, "printer_manufacturer", "name"),
          "type"         => printer_type(json),
          "size"         => size.empty? ? nil : size.join("x"),
          "status"       => Fields.value(json, "status"),
        }
      end

      private def filter_records(records : Array(Record), options : Options) : Array(Record)
        records = filter_by(records, options, "status")
        records = filter_by(records, options, "type")
        filter_by(records, options, "manufacturer")
      end

      private def local_filters?(options : Options) : Bool
        %w[status type manufacturer query search].any? { |name| options.flags.set?(name) }
      end

      private def fetch_all_pages(& : (Int32, Int32) -> Page) : Array(JSON::Any)
        per_page = max_limit || MAX_PAGE_SIZE
        page_number = 1
        records = [] of JSON::Any
        total_count = 0
        first_page = true

        loop do
          page = yield page_number, per_page
          if first_page
            total_count = page.total_count
            first_page = false
          end

          records.concat(page.records)
          break if page.records.empty?
          break if page.records.size < per_page
          break if page.total_pages > 0 && page_number >= page.total_pages
          break if total_count > 0 && records.size >= total_count
          break if page_number == Int32::MAX

          page_number += 1
        end

        records
      end

      private def page_slice(records : Array(Record), options : Options) : Array(Record)
        limit = limit(options)
        offset = (page_number(options) - 1).to_i64 * limit
        return [] of Record if offset >= records.size

        records[offset.to_i32, limit]? || [] of Record
      end

      private def limit(options : Options) : Int32
        optional_positive(options, "limit") || DEFAULT_LIMIT
      end

      # The label the account gave the printer, or its catalog name.
      private def name(json : JSON::Any) : String?
        Fields.value(json, "custom_name").try(&.presence) || Fields.value(json, "name")
      end

      private def printer_type(json : JSON::Any) : String?
        value = Fields.value(json, "printer_type")
        value.try { |type| TYPES[type]? } || value
      end
    end

    register PrintersList.new
  end
end
