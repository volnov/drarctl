require "../../command"

module Drar
  module CLI
    class PrinterManufacturersList < Command
      getter resource : String = "printer-manufacturers"
      getter action : String = "list"
      getter summary : String = "List printer manufacturers"

      def run(options : Options, output : IO) : Int32
        records = options.client.printer_manufacturers.map do |json|
          Record{
            "id"   => Fields.value(json, "id"),
            "name" => Fields.value(json, "name"),
          }
        end

        options.formatter.summary output, records.size, records.size, resource
        options.formatter.list output, records

        EXIT_SUCCESS
      end
    end

    register PrinterManufacturersList.new
  end
end
