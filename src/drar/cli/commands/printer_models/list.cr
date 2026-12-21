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

      def examples : Array(String)
        [
          "drarctl printer-models list",
          "drarctl printer-models list --manufacturer=Prusa --type=FDM",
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

      # Checked after the shared search flags, so a bad sort names itself first.
      def validate_search(options : Options) : Nil
        super
        validate_cursor_limit(options, page_size(options))
      end

      # A limit above one page is only stable with the ascending id cursor.
      private def validate_cursor_limit(options : Options, limit : Int32) : Nil
        return if limit <= MAX_PAGE_SIZE
        sort = marten_sort(options)
        return if sort.nil? || sort == "id"

        raise UsageError.new("--limit above #{MAX_PAGE_SIZE} needs the default id sort")
      end

      def setup(parser : OptionParser, flags : Flags) : Nil
        setup_output parser, flags
        setup_search parser, flags
        flags.on parser, "--limit=N", "Number of records to fetch (default 30; max 100 per page, larger limits paginate on the id sort)"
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
        if type
          # The endpoint has no type filter, so the whole catalog is read by
          # id, then filtered and sorted here.
          filters.delete("sort")
          raw, _total = fetch_models(options, filters, since(options) || 0_i64, nil)
          records = raw.map { |json| record(json) }.select { |entry| entry["type"]? == type }
          records = sort_local(records, options)
          remember_total(records.size)
          records.first(page_size(options))
        else
          raw, total = fetch_models(options, filters, since(options) || 0_i64, page_size(options))
          remember_total(total)
          raw.map { |json| record(json) }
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
        cursor_pages = cursor_pagination?(filters)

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
          break if stop_reading?(page, records, size, limit, total, cursor_pages)
          last_id = page.records.last["id"]?.try(&.as_i64?)
          break unless last_id
          cursor = last_id
        end

        {limit ? records.first(limit) : records, total}
      end

      # Whether the records read so far fill the request or the catalog.
      private def stop_reading?(
        page : Page,
        records : Array(JSON::Any),
        size : Int32,
        limit : Int32?,
        total : Int32,
        cursor_pages : Bool,
      ) : Bool
        return true if page.records.empty?
        return true if limit && records.size >= limit
        return true if total > 0 && records.size >= total
        # The id cursor is only stable for the default ascending id sort.
        return true unless cursor_pages

        page.records.size < size
      end

      private def cursor_pagination?(filters : Hash(String, String)) : Bool
        sort = filters["sort"]?
        sort.nil? || sort == "id"
      end

      # Orders *records* by `--sort` after a local filter.
      private def sort_local(records : Array(Record), options : Options) : Array(Record)
        sort = sort_order(options)
        return records unless sort
        return records if records.empty?

        field, descending = sort_field(sort)
        keyed = records.map_with_index { |record, index| {sort_key(record[field]?.to_s), index, record} }
        keyed.sort! do |left, right|
          order = (left[0] <=> right[0]) || 0
          order = -order if descending
          order = (left[1] <=> right[1]) || 0 if order == 0
          order
        end
        keyed.map { |entry| entry[2] }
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
        return value if value.matches?(ID)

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
        value = text(options, "manufacturer")
        return unless value
        return value unless value.matches?(ID)
        number = value.to_i64?
        return value if number && number > 0

        raise UsageError.new("--manufacturer needs a positive number")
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
