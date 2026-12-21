require "../../command"

module Drar
  module CLI
    # Edits a printer's fields, and changes its status when `--status` is given.
    class PrintersUpdate < Command
      getter resource : String = "printers"
      getter action : String = "update"
      getter summary : String = "Update a printer"
      getter arity : Arity = Arity::One
      getter usage_arguments : String = "<id>"

      def examples : Array(String)
        [
          %(drarctl printers update 7 --name="Prusa MK4"),
          "drarctl printers update 7 --status=maintenance",
        ]
      end

      # What the API accepts for a printer's type.
      TYPES = %w[FDM SLA]

      # The statuses a printer can be in.
      STATUSES = %w[working updating broken maintenance]

      # The JSON field each flag sets, in request order.
      FIELDS = [
        {"name", "name"},
        {"custom_name", "custom-name"},
        {"x_size", "x-size"},
        {"y_size", "y-size"},
        {"z_size", "z-size"},
        {"printer_type", "printer-type"},
        {"printer_manufacturer_id", "printer-manufacturer-id"},
        {"printer_model_id", "printer-model-id"},
        {"filament_size_id", "filament-size-id"},
        {"image_url", "image-url"},
      ]

      def setup(parser : OptionParser, flags : Flags) : Nil
        flags.on parser, "--name=NAME", "Printer name"
        flags.on parser, "--custom-name=NAME", "Custom printer name"
        flags.on parser, "--x-size=N", "X build volume in mm"
        flags.on parser, "--y-size=N", "Y build volume in mm"
        flags.on parser, "--z-size=N", "Z build volume in mm"
        flags.on parser, "--printer-type=TYPE", "Printer type: #{TYPES.join(" or ")}"
        flags.on parser, "--printer-manufacturer-id=N", "Printer manufacturer id"
        flags.on parser, "--printer-model-id=N", "Printer model id"
        flags.on parser, "--filament-size-id=N", "Filament size id"
        flags.on parser, "--image-url=URL", "Printer image URL"
        flags.on parser, "--status=STATUS", "Printer status (#{STATUSES.join(", ")})"
      end

      def run(options : Options, output : IO) : Int32
        id = id_argument(options)
        fields = collect_fields(options)
        status = status_value(options)
        raise UsageError.new("printers update needs at least one field") if fields.empty? && status.nil?
        options.client.update_printer(id, fields) unless fields.empty?
        options.client.printer_status(id, status) if status
        options.formatter.single output, Record{"id" => id}

        EXIT_SUCCESS
      end

      # The flags that were passed, keyed by JSON field, refusing empty and
      # invalid values.
      private def collect_fields(options : Options) : Hash(String, String?)
        fields = {} of String => String?
        FIELDS.each do |key, flag|
          next unless options.flags.set?(flag)
          value = options.flags[flag].to_s
          raise UsageError.new("--#{flag} needs a value") if value.empty?
          fields[key] = typed_value(key, flag, value)
        end
        fields
      end

      # The status `--status` names, refusing an empty or unknown one.
      private def status_value(options : Options) : String?
        return unless options.flags.set?("status")
        value = options.flags["status"].to_s
        raise UsageError.new("--status needs a value") if value.empty?
        return value if STATUSES.includes?(value)

        raise UsageError.new("--status must be one of #{STATUSES.join(", ")}")
      end

      private def typed_value(key : String, flag : String, value : String) : String
        case key
        when "x_size", "y_size", "z_size"
          positive_i32(value, flag).to_s
        when "printer_manufacturer_id", "printer_model_id", "filament_size_id"
          positive_i64(value, flag).to_s
        when "printer_type"
          printer_type(value)
        else
          value
        end
      end

      private def positive_i32(value : String, flag : String) : Int32
        number = value.to_i32?
        raise UsageError.new("--#{flag} needs a positive number") unless number && number > 0
        number
      end

      private def positive_i64(value : String, flag : String) : Int64
        number = value.to_i64?
        raise UsageError.new("--#{flag} needs a positive number") unless number && number > 0
        number
      end

      private def printer_type(value : String) : String
        type = value.upcase
        return type if TYPES.includes?(type)

        raise UsageError.new("--printer-type must be one of #{TYPES.join(", ")}")
      end
    end

    register PrintersUpdate.new
  end
end
