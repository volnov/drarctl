require "../../command"

module Drar
  module CLI
    class PrinterModelsList < Command
      getter resource : String = "printer-models"
      getter action : String = "list"
      getter summary : String = "List known printer models"
      getter arity : Arity = Arity::None

      def setup(parser : OptionParser, flags : Flags) : Nil
        flags.on parser, "--manufacturer-id=ID", "Filter by manufacturer id"
        flags.on parser, "--manufacture-id=ID", "Filter by manufacturer id"
      end

      def run(options : Options, output : IO) : Int32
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

        options.formatter.summary output, records.size, records.size, resource
        options.formatter.list output, records

        EXIT_SUCCESS
      end
    end

    register PrinterModelsList.new
  end
end
