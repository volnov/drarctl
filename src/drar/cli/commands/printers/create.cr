require "../../command"

module Drar
  module CLI
    class PrintersCreate < Command
      getter resource : String = "printers"
      getter action : String = "create"
      getter summary : String = "Add a printer to the account"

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
      end

      def run(options : Options, output : IO) : Int32
        fields = collect_fields(options)
        raise UsageError.new("printers create needs --name") unless fields.has_key?("name")
        json = options.client.create_printer(fields)
        id = json["id"]?.try(&.to_s)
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

    register PrintersCreate.new
  end
end
