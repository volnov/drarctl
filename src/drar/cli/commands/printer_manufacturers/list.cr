require "../../list_command"

module Drar
  module CLI
    # Lists printer manufacturers.
    class PrinterManufacturersList < ListCommand
      getter resource : String = "printer-manufacturers"
      getter action : String = "list"
      getter summary : String = "List printer manufacturers"

      def examples : Array(String)
        [
          "drarctl printer-manufacturers list",
          "drarctl printer-manufacturers list --query=Prusa --limit=5",
        ]
      end

      def web_path(options : Options) : String
        "/profile/equipment/printers"
      end

      def sortable_fields : Array(String)?
        %w[id name]
      end

      def validate(options : Options) : Nil
        local_limit(options)
      end

      def setup(parser : OptionParser, flags : Flags) : Nil
        setup_output parser, flags
        setup_search parser, flags
        setup_local_limit parser, flags
      end

      def records_for(options : Options) : Array(Record)
        records = options.client.printer_manufacturers.map do |json|
          Record{
            "id"   => Fields.value(json, "id"),
            "name" => Fields.value(json, "name"),
          }
        end

        records = narrow(records, options)
        remember_total(records.size)
        records.first(local_limit(options))
      end
    end

    register PrinterManufacturersList.new
  end
end
