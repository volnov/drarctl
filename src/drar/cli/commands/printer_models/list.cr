require "../../list_command"

module Drar
  module CLI
    class PrinterModelsList < ListCommand
      getter resource : String = "printer-models"
      getter action : String = "list"
      getter summary : String = "List known printer models"
      getter arity : Arity = Arity::None

      def web_path(options : Options) : String
        "/profile/equipment/printers"
      end

      def sortable_fields : Array(String)?
        %w[id name type x y z]
      end

      def validate(options : Options) : Nil
      end

      def setup(parser : OptionParser, flags : Flags) : Nil
        setup_output parser, flags
        setup_search parser, flags
        flags.on parser, "--manufacturer-id=ID", "Filter by manufacturer id"
        flags.on parser, "--manufacture-id=ID", "Filter by manufacturer id"
      end

      def records_for(options : Options) : Array(Record)
        manufacturer_id = if options.flags.set?("manufacturer-id")
                            options.flags["manufacturer-id"]
                          elsif options.flags.set?("manufacture-id")
                            options.flags["manufacture-id"]
                          end

        models = if manufacturer_id
                   options.client.printer_models(manufacturer_id)
                 else
                   options.client.printer_manufacturers.flat_map do |manufacturer|
                     id = Fields.value(manufacturer, "id")
                     id ? options.client.printer_models(id) : [] of JSON::Any
                   end
                 end

        records = models.map do |json|
          Record{
            "id"   => Fields.value(json, "id"),
            "name" => Fields.value(json, "name"),
            "type" => Fields.value(json, "printer_type"),
            "x"    => Fields.value(json, "x_size"),
            "y"    => Fields.value(json, "y_size"),
            "z"    => Fields.value(json, "z_size"),
          }
        end

        narrow(records, options)
      end
    end

    register PrinterModelsList.new
  end
end
