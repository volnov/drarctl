require "../../list_command"

module Drar
  module CLI
    class PrinterManufacturersList < ListCommand
      getter resource : String = "printer-manufacturers"
      getter action : String = "list"
      getter summary : String = "List printer manufacturers"

      def web_path(options : Options) : String
        "/profile/equipment/printers"
      end

      def sortable_fields : Array(String)?
        %w[id name]
      end

      def validate(options : Options) : Nil
      end

      def setup(parser : OptionParser, flags : Flags) : Nil
        setup_pagination parser, flags
        setup_output parser, flags
        setup_search parser, flags
      end

      def records_for(options : Options) : Array(Record)
        records = options.client.printer_manufacturers.map do |json|
          Record{
            "id"   => Fields.value(json, "id"),
            "name" => Fields.value(json, "name"),
          }
        end

        full = records.size
        records = narrow(records, options)
        remember_total(full)
        records.first(page_size(options))
      end
    end

    register PrinterManufacturersList.new
  end
end
