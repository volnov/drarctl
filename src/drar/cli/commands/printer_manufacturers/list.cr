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
        limit(options)
      end

      def setup(parser : OptionParser, flags : Flags) : Nil
        setup_output parser, flags
        setup_search parser, flags
        flags.on parser, "--limit=N", "Number of records to show (default 30)"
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
        records.first(limit(options))
      end

      private def limit(options : Options) : Int32
        optional_positive(options, "limit") || DEFAULT_LIMIT
      end
    end

    register PrinterManufacturersList.new
  end
end
