require "../../list_command"

module Drar
  module CLI
    # Lists known printer models from the global catalog endpoint.
    class PrinterModelsList < ListCommand
      getter resource : String = "printer-models"
      getter action : String = "list"
      getter summary : String = "List known printer models"

      # A `--manufacturer` value that names a manufacturer by id, not by name.
      ID = /\A[+-]?\d+\z/

      # What the API calls each printer type, by its number.
      TYPES = {"0" => "FDM", "1" => "SLA"}

      def examples : Array(String)
        [
          "drarctl printer-models list",
          "drarctl printer-models list --manufacturer=Prusa --type=FDM",
          "drarctl printer-models list --query=MK4",
          "drarctl printer-models list --since=10 --limit=50",
        ]
      end

      def web_path(options : Options) : String
        "/profile/equipment/printers"
      end

      def sortable_fields : Array(String)?
        %w[id name]
      end

      # The API sorts the records.
      def sorts_locally? : Bool
        false
      end

      def validate(options : Options) : Nil
        page_size(options)
        since(options)
        choice(options, "type", PRINTER_TYPES)
        manufacturer(options)
      end

      def setup(parser : OptionParser, flags : Flags) : Nil
        setup_output parser, flags
        setup_search parser, flags
        flags.on parser, "--limit=N", "Number of records to fetch (default 30; max 100 per page, larger limits paginate)"
        flags.on parser, "--since=ID", "Only list models with an id greater than ID"
        flags.on parser, "--type=TYPE", "Filter by printer type (#{PRINTER_TYPES.join(" or ")})"
        flags.on parser, "--manufacturer=ID|NAME", "Filter by manufacturer id or name"
      end

      def records_for(options : Options) : Array(Record)
        manufacturer_id = manufacturer_id(options)
        # A name that matches no manufacturer has no models.
        if manufacturer_id == "0"
          remember_total(0)
          return [] of Record
        end

        filters = Hash(String, String).new
        add filters, "manufacturer", manufacturer_id
        add filters, "q", search_query(options)
        add filters, "sort", marten_sort(options)

        type = choice(options, "type", PRINTER_TYPES)
        limit = type ? nil : page_size(options)
        raw, total = fetch_models(options, filters, since(options) || 0_i64, limit)
        records = raw.map { |json| record(json) }

        if type
          # The endpoint has no type filter, so it is applied here.
          records = records.select { |entry| printer_type(entry["type"]?) == type }
          remember_total(records.size)
          records.first(page_size(options))
        else
          remember_total(total)
          records
        end
      end

      # Reads the catalog up to *limit* records (all of it when nil), following
      # the id cursor. Returns the records and the first page's total count.
      private def fetch_models(
        options : Options,
        filters : Hash(String, String),
        since : Int64,
        limit : Int32?,
      ) : {Array(JSON::Any), Int32}
        records = [] of JSON::Any
        total = 0
        cursor = since
        first = true

        loop do
          remaining = limit.try { |value| value - records.size } || MAX_PAGE_SIZE
          break if remaining <= 0
          size = Math.min(remaining, MAX_PAGE_SIZE)
          page = options.client.printer_models(cursor, size, filters)

          if first
            total = page.total_count
            first = false
          end

          records.concat(page.records)
          break if stop_reading?(options, page, records, size, limit, total)
          last_id = page.records.last["id"]?.try(&.as_i64?)
          break unless last_id
          cursor = last_id
        end

        {limit ? records.first(limit) : records, total}
      end

      # Whether the records read so far fill the request or the catalog.
      private def stop_reading?(
        options : Options,
        page : Page,
        records : Array(JSON::Any),
        size : Int32,
        limit : Int32?,
        total : Int32,
      ) : Bool
        return true if page.records.empty?
        return true if limit && records.size >= limit
        return true if total > 0 && records.size >= total
        # The id cursor is only stable for the default ascending id sort.
        return true unless cursor_pagination?(options)

        page.records.size < size
      end

      private def cursor_pagination?(options : Options) : Bool
        sort = marten_sort(options)
        sort.nil? || sort == "id"
      end

      private def record(json : JSON::Any) : Record
        size = [Fields.value(json, "x_size"), Fields.value(json, "y_size"), Fields.value(json, "z_size")].compact
        Record{
          "id"            => Fields.value(json, "id"),
          "name"          => Fields.value(json, "name"),
          "manufacturer"  => Fields.value(json, "printer_manufacturer", "name"),
          "type"          => Fields.value(json, "printer_type"),
          "size"          => size.empty? ? nil : size.join("x"),
          "filament_size" => Fields.value(json, "filament_size", "name"),
        }
      end

      # The manufacturer id `--manufacturer` names, or `nil` without the flag.
      # `0` means a name that matches no manufacturer.
      private def manufacturer_id(options : Options) : String?
        value = manufacturer(options)
        return unless value
        return value.to_i32.to_s if value.matches?(ID)

        wanted = value.downcase
        options.client.printer_manufacturers.each do |entry|
          name = Fields.value(entry, "name")
          next unless name && name.downcase == wanted
          return Fields.value(entry, "id") || "0"
        end
        "0"
      end

      # The checked `--manufacturer` value, or `nil` when it was not passed.
      private def manufacturer(options : Options) : String?
        value = text(options, "manufacturer").try(&.strip)
        return unless value
        raise UsageError.new("--manufacturer needs a value") if value.empty?
        return value unless value.matches?(ID)
        number = value.to_i32?
        return value if number && number > 0

        raise UsageError.new("--manufacturer needs a positive number")
      end

      # The type of a model, with a numeric enum mapped to its name.
      private def printer_type(value : Field) : String
        text = value.to_s
        TYPES[text]? || text.upcase
      end

      # The checked `--since` anchor, or `nil` when it was not passed.
      private def since(options : Options) : Int64?
        value = text(options, "since")
        return unless value
        number = value.to_i64?
        return number if number && number >= 0

        raise UsageError.new("--since needs a non-negative number")
      end
    end

    register PrinterModelsList.new
  end
end
