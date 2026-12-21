require "../../list_command"

module Drar
  module CLI
    class PrinterModelsList < ListCommand
      getter resource : String = "printer-models"
      getter action : String = "list"
      getter summary : String = "List known printer models"

      def web_path(options : Options) : String
        "/profile/equipment/printers"
      end

      def sortable_fields : Array(String)?
        %w[id name]
      end

      def validate(options : Options) : Nil
      end

      def setup(parser : OptionParser, flags : Flags) : Nil
        setup_output parser, flags
        setup_search parser, flags
        flags.on parser, "--limit=N", "Number of records to show"
        flags.on parser, "--type=TYPE", "Filter by printer type (FDM or SLA)"
        flags.on parser, "--manufacturer-id=ID", "Filter by manufacturer id"
        flags.on parser, "--manufacture-id=ID", "Filter by manufacturer id"
      end

      def records_for(options : Options) : Array(Record)
        manufacturer_id = if options.flags.set?("manufacturer-id")
                            options.flags["manufacturer-id"]
                          elsif options.flags.set?("manufacture-id")
                            options.flags["manufacture-id"]
                          end

        records = if manufacturer_id
                    options.client.printer_models(manufacturer_id)
                  else
                    options.client.printer_manufacturers.flat_map do |manufacturer|
                      id = Fields.value(manufacturer, "id")
                      next [] of JSON::Any unless id
                      begin
                        options.client.printer_models(id)
                      rescue
                        [] of JSON::Any
                      end
                    end
                  end

        mapped = records.map do |json|
          size = [Fields.value(json, "x_size"), Fields.value(json, "y_size"), Fields.value(json, "z_size")].compact
          Record{
            "id"   => Fields.value(json, "id"),
            "name" => Fields.value(json, "name"),
            "type" => Fields.value(json, "printer_type"),
            "size" => size.empty? ? nil : size.join("x"),
          }
        end

        if type = text(options, "type")
          mapped = mapped.select { |r| r["type"]?.to_s.downcase == type.downcase }
        end

        if type = text(options, "type")
          mapped = mapped.select { |r| r["type"]?.to_s.downcase == type.downcase }
        end

        if query = search_query(options)
          needle = query.downcase
          mapped = mapped.select { |r| r.each_value.any?(&.to_s.downcase.includes?(needle)) }
        end

        sort = sort_order(options)
        if sort
          field, descending = sort_field(sort)
          keyed = mapped.map_with_index { |record, index| {sort_key(record[field]?.to_s), index, record} }
          keyed.sort! do |left, right|
            order = (left[0] <=> right[0]) || 0
            order = -order if descending
            order = (left[1] <=> right[1]) || 0 if order == 0
            order
          end
          mapped = keyed.map { |entry| entry[2] }
        end

        full = mapped.size
        remember_total(full)
        limit = (options.flags.set?("limit") ? options.flags["limit"] : nil).try(&.to_i?) || 30
        mapped.first(limit)
      end
    end

    register PrinterModelsList.new
  end
end
