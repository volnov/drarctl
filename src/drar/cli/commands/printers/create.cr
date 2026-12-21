require "../../command"

module Drar
  module CLI
    # Adds a printer to the account, validating the required fields before the
    # API is called.
    class PrintersCreate < Command
      getter resource : String = "printers"
      getter action : String = "create"
      getter summary : String = "Add a printer to the account"

      # What the API accepts for a printer's type.
      TYPES = %w[FDM SLA]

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

      # The fields every create must send, and the flag that sets each. `name`
      # is required only when no printer model is given.
      REQUIRED = [
        {"name", "name"},
        {"x_size", "x-size"},
        {"y_size", "y-size"},
        {"z_size", "z-size"},
        {"printer_type", "printer-type"},
        {"printer_manufacturer_id", "printer-manufacturer-id"},
      ]

      def examples : Array(String)
        [
          %(drarctl printers create --name="Prusa MK4" --x-size=250 --y-size=210 --z-size=220 --printer-type=FDM --printer-manufacturer-id=1),
          %(drarctl printers create --x-size=120 --y-size=68 --z-size=150 --printer-type=SLA --printer-manufacturer-id=2 --printer-model-id=10),
        ]
      end

      def setup(parser : OptionParser, flags : Flags) : Nil
        flags.on parser, "--name=NAME", "Printer name (required unless --printer-model-id is given)"
        flags.on parser, "--custom-name=NAME", "Custom printer name"
        flags.on parser, "--x-size=N", "X build volume in mm (required)"
        flags.on parser, "--y-size=N", "Y build volume in mm (required)"
        flags.on parser, "--z-size=N", "Z build volume in mm (required)"
        flags.on parser, "--printer-type=TYPE", "Printer type: #{TYPES.join(" or ")} (required)"
        flags.on parser, "--printer-manufacturer-id=N", "Printer manufacturer id (required)"
        flags.on parser, "--printer-model-id=N", "Printer model id (optional)"
        flags.on parser, "--filament-size-id=N", "Filament size id"
        flags.on parser, "--image-url=URL", "Printer image URL"
      end

      def run(options : Options, output : IO) : Int32
        raw = read_fields(options)
        require_fields(raw)
        fields = build_fields(raw)
        json = options.client.create_printer(fields)
        id = json["id"]?.try(&.to_s)
        options.formatter.single output, Record{"id" => id}

        EXIT_SUCCESS
      end

      # The flags that were passed, keyed by JSON field, refusing empty values.
      private def read_fields(options : Options) : Hash(String, String)
        fields = {} of String => String
        FIELDS.each do |key, flag|
          next unless options.flags.set?(flag)
          value = options.flags[flag].to_s
          raise UsageError.new("--#{flag} needs a value") if value.empty?
          fields[key] = value
        end
        fields
      end

      # Reports every missing required flag at once.
      private def require_fields(raw : Hash(String, String)) : Nil
        missing = REQUIRED.compact_map do |key, flag|
          next if key == "name" && raw.has_key?("printer_model_id")
          next if raw.has_key?(key)

          "--#{flag}"
        end
        return if missing.empty?

        raise UsageError.new("printers create needs #{missing.join(", ")}")
      end

      private def build_fields(raw : Hash(String, String)) : Hash(String, String?)
        fields = {} of String => String?
        FIELDS.each do |key, flag|
          value = raw[key]?
          next unless value
          fields[key] = typed_value(key, flag, value)
        end
        fields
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

    register PrintersCreate.new
  end
end
