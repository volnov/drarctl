require "../../command"

module Drar
  module CLI
    # Changes a printer's status, given as an argument or with `--status`.
    class PrintersStatus < Command
      getter resource : String = "printers"
      getter action : String = "status"
      getter summary : String = "Change a printer's status"
      getter arity : Arity = Arity::List

      def examples : Array(String)
        [
          "drarctl printers status 7 working",
          "drarctl printers status 7 --status=broken",
        ]
      end

      def setup(parser : OptionParser, flags : Flags) : Nil
        flags.on parser, "--status=STATUS", "Printer status (working, updating, broken)"
      end

      def run(options : Options, output : IO) : Int32
        id = options.arguments.first
        status = resolve_status(options)
        json = options.client.printer_status(id, status)

        record = Record{
          "id"         => Fields.value(json, "id"),
          "name"       => Fields.value(json, "custom_name").try(&.presence) || Fields.value(json, "name"),
          "model"      => Fields.value(json, "printer_model", "name"),
          "type"       => printer_type(json),
          "status"     => Fields.value(json, "status"),
          "moderation" => Fields.value(json, "moderation_state"),
        }
        options.formatter.single output, record

        EXIT_SUCCESS
      end

      private def resolve_status(options : Options) : String
        if options.arguments.size > 1
          options.arguments[1]
        elsif options.flags.set?("status")
          options.flags["status"].to_s
        else
          raise UsageError.new("printers status needs a status")
        end
      end

      private def printer_type(json : JSON::Any) : String?
        value = Fields.value(json, "printer_type")
        TYPES[value]? || value
      end

      TYPES = {"0" => "FDM", "1" => "SLA"}
    end

    register PrintersStatus.new
  end
end
