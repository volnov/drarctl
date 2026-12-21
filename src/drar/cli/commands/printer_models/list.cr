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
        limit(options)
        choice(options, "type", PRINTER_TYPES)
        manufacturer_id(options)
      end

      def setup(parser : OptionParser, flags : Flags) : Nil
        setup_output parser, flags
        setup_search parser, flags
        flags.on parser, "--limit=N", "Number of records to show (default 30)"
        flags.on parser, "--type=TYPE", "Filter by printer type (#{PRINTER_TYPES.join(" or ")})"
        flags.on parser, "--manufacturer-id=ID", "Filter by manufacturer id"
        flags.on parser, "--manufacture-id=ID", "Filter by manufacturer id"
      end

      def records_for(options : Options) : Array(Record)
        manufacturer_id = manufacturer_id(options)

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
          mapped = mapped.select { |record| record["type"]?.to_s.downcase == type.downcase }
        end

        records = narrow(mapped, options)
        remember_total(records.size)
        records.first(limit(options))
      end

      private def manufacturer_id(options : Options) : String?
        value = aliased(options, "manufacturer-id", "manufacture-id")
        return unless value
        name = options.flags.given?("manufacturer-id") ? "manufacturer-id" : "manufacture-id"
        number = value.to_i32?
        raise UsageError.new("--#{name} needs a positive number") unless number && number > 0

        number.to_s
      end

      private def limit(options : Options) : Int32
        optional_positive(options, "limit") || DEFAULT_LIMIT
      end
    end

    register PrinterModelsList.new
  end
end
