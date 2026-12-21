require "../../command"

module Drar
  module CLI
    # Edits a printer's fields, and changes its status when `--status` is given.
    class PrintersUpdate < Command
      getter resource : String = "printers"
      getter action : String = "update"
      getter summary : String = "Update a printer"
      getter arity : Arity = Arity::One

      def examples : Array(String)
        [
          %(drarctl printers update 7 --name="Prusa MK4"),
          "drarctl printers update 7 --status=maintenance",
        ]
      end

      def setup(parser : OptionParser, flags : Flags) : Nil
        flags.on parser, "--name=NAME", "Printer name"
        flags.on parser, "--custom-name=NAME", "Custom printer name"
        flags.on parser, "--x-size=N", "X build volume"
        flags.on parser, "--y-size=N", "Y build volume"
        flags.on parser, "--z-size=N", "Z build volume"
        flags.on parser, "--printer-type=TYPE", "Printer type (FDM or SLA)"
        flags.on parser, "--printer-manufacturer-id=N", "Printer manufacturer id"
        flags.on parser, "--printer-model-id=N", "Printer model id"
        flags.on parser, "--filament-size-id=N", "Filament size id"
        flags.on parser, "--image-url=URL", "Printer image URL"
        flags.on parser, "--status=STATUS", "Printer status (working, updating, broken)"
      end

      def run(options : Options, output : IO) : Int32
        id = options.arguments.first
        fields = collect_fields(options)
        raise UsageError.new("printers update needs at least one field") if fields.empty? && !options.flags.set?("status")
        options.client.update_printer(id, fields) unless fields.empty?
        if status = options.flags.set?("status") ? options.flags["status"] : nil
          options.client.printer_status(id, status)
        end
        options.formatter.single output, Record{"id" => id}

        EXIT_SUCCESS
      end

      private def collect_fields(options : Options) : Hash(String, String?)
        fields = {} of String => String?
        {
          "name"                    => "name",
          "custom_name"             => "custom-name",
          "x_size"                  => "x-size",
          "y_size"                  => "y-size",
          "z_size"                  => "z-size",
          "printer_type"            => "printer-type",
          "printer_manufacturer_id" => "printer-manufacturer-id",
          "printer_model_id"        => "printer-model-id",
          "filament_size_id"        => "filament-size-id",
          "image_url"               => "image-url",
        }.each do |key, flag|
          value = options.flags.set?(flag) ? options.flags[flag] : nil
          fields[key] = value if value
        end
        fields
      end
    end

    register PrintersUpdate.new
  end
end
