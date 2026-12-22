require "../../command"

module Drar
  module CLI
    # Changes a printer's status, the only field the web app edits too.
    class PrintersUpdate < Command
      getter resource : String = "printers"
      getter action : String = "update"
      getter summary : String = "Update a printer"
      getter arity : Arity = Arity::One
      getter usage_arguments : String = "<id>"

      def examples : Array(String)
        [
          "drarctl printers update 7 --status=maintenance",
        ]
      end

      # Maps a server field error back to the flag that sets it.
      def field_flag(field : String) : String?
        "status" if field == "status"
      end

      def setup(parser : OptionParser, flags : Flags) : Nil
        flags.on parser, "--status=STATUS", "Printer status (#{PrinterStatus::STATUSES.join(", ")}), required"
      end

      def run(options : Options, output : IO) : Int32
        id = id_argument(options)
        status = PrinterStatus.read(options)
        raise UsageError.new("printers update needs --status") unless status
        options.client.printer_status(id, status)
        options.formatter.single output, Record{"id" => id}

        EXIT_SUCCESS
      end
    end

    register PrintersUpdate.new
  end
end
