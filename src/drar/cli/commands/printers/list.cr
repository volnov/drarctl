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
          "drarctl printers list --type=SLA --limit=10",
          "drarctl printers list --sort=-name --limit=10",
          "drarctl printers list --web",
        ]
      end

      def web_path(options : Options) : String
        "/profile/equipment/printers"
      end

      # A numeric `--manufacturer` value: an id, not a name.
      ID = /\A[+-]?\d+\z/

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
        page_size(options)
        PrinterStatus.read(options)
        printer_type(options)
        manufacturer(options)
      end

      def setup(parser : OptionParser, flags : Flags) : Nil
        setup_limit parser, flags
        setup_output parser, flags
        setup_search parser, flags
        flags.on parser, "--status=STATUS", "Filter by status (#{PrinterStatus::STATUSES.join(", ")})"
        flags.on parser, "--type=ID|NAME", "Filter by printer type (#{PRINTER_TYPES.join(" or ")}, or the type id 0 or 1; sent as printer_type)"
        flags.on parser, "--manufacturer=ID|NAME", "Filter by manufacturer id or name"
      end

      def records_for(options : Options) : Array(Record)
        filters = Hash(String, String).new
        add filters, "sort", marten_sort(options)
        add filters, "printer_type", printer_type(options)

        local = local_filters?(options)
        raw = if local
                fetch_all_pages { |page, per_page| options.client.printers(page, per_page, filters) }
              else
                fetch_pages(options) { |page, per_page| options.client.printers(page, per_page, filters) }
              end
        raw = filter_raw(raw, options)
        records = filter_by(raw.map { |json| record(json) }, options, "status")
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

      # Keeps the API records matching --type and --manufacturer, before they
      # are turned into rows, so an id can match the API's nested fields.
      private def filter_raw(raw : Array(JSON::Any), options : Options) : Array(JSON::Any)
        type = printer_type(options)
        manufacturer = manufacturer(options)
        return raw unless type || manufacturer

        raw.select do |json|
          next false if type && printer_type(json) != type
          next false unless manufacturer_matches?(json, manufacturer)
          true
        end
      end

      private def manufacturer_matches?(json : JSON::Any, value : String?) : Bool
        return true unless value
        if value.matches?(ID)
          id = Fields.value(json, "printer_manufacturer", "id") ||
               Fields.value(json, "printer_manufacturer_id")
          return id == value.to_i64?.to_s
        end

        name = Fields.value(json, "printer_manufacturer", "name")
        name ? name.downcase == value.downcase : false
      end

      # The checked --manufacturer value, or nil when it was not passed.
      private def manufacturer(options : Options) : String?
        value = text(options, "manufacturer")
        return unless value
        return value unless value.matches?(ID)

        number = value.to_i64?
        raise UsageError.new("--manufacturer needs a positive number") unless number && number > 0
        number.to_s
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
        records.first(limit(options))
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
        value.try { |type| Dictionary.printer_type_name(type) || type }
      end
    end

    register PrintersList.new
  end
end
