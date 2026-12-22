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
        {"printer_model_id", "model"},
        {"filament_size_id", "filament-size-id"},
        {"image_url", "image-url"},
      ]

      # The fields every create must send when no model is given, and the flag
      # that sets each. A model fills them in.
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
          %(drarctl printers create --model=MK4),
          %(drarctl printers create --model=MK4 --custom-name="Workshop MK4"),
        ]
      end

      def setup(parser : OptionParser, flags : Flags) : Nil
        flags.on parser, "--name=NAME", "Printer name (required unless --model is given; overrides it)"
        flags.on parser, "--custom-name=NAME", "Custom printer name (null with --model unless given)"
        flags.on parser, "--x-size=N", "X build volume in mm (required unless --model is given; overrides it)"
        flags.on parser, "--y-size=N", "Y build volume in mm (required unless --model is given; overrides it)"
        flags.on parser, "--z-size=N", "Z build volume in mm (required unless --model is given; overrides it)"
        flags.on parser, "--printer-type=TYPE", "Printer type: #{TYPES.join(" or ")} (required unless --model is given; overrides it)"
        flags.on parser, "--printer-manufacturer-id=N", "Printer manufacturer id (required unless --model is given; overrides it)"
        flags.on parser, "--model=ID|NAME", "Printer model id or name; fills the other fields"
        flags.on parser, "--filament-size-id=N", "Filament size id (overrides the model)"
        flags.on parser, "--image-url=URL", "Printer image URL (overrides the model)"
      end

      def run(options : Options, output : IO) : Int32
        raw = read_fields(options)
        require_fields(raw)
        model = raw.delete("printer_model_id")
        # Validate the locally known flags before the catalog reads of a model.
        fields = build_fields(raw)
        fields = autofill_model(options, model).merge(fields) if model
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

      # Reports every missing required flag at once. A model stands in for all
      # of them, and any flag that is still passed overrides it.
      private def require_fields(raw : Hash(String, String)) : Nil
        return if raw.has_key?("printer_model_id")

        missing = REQUIRED.compact_map do |key, flag|
          next if raw.has_key?(key)

          "--#{flag}"
        end
        return if missing.empty?

        raise UsageError.new("printers create needs #{missing.join(", ")}")
      end

      # Whether a --model value is meant as an id. A whole number, optionally
      # with a fraction, is checked as one; `10-inch` or `3D-Printer` stay names.
      private def model_id?(value : String) : Bool
        value.matches?(/\A[+-]?\d+(?:\.\d+)?\z/)
      end

      # The catalog record --model names: a positive id, or a name matched
      # case-insensitively in the catalog.
      private def resolve_model(options : Options, value : String) : JSON::Any
        if model_id?(value)
          id = positive_i64(value, "model").to_s
          return catalog_model(options, id, value)
        end

        matches = catalog_models(options).select { |model| model_name?(model, value) }
        ids = matches.compact_map { |model| Fields.value(model, "id") }.uniq!
        return matches.first if ids.size == 1
        raise UsageError.new(%(--model has no printer model "#{value}")) if ids.empty?

        raise UsageError.new(%(--model "#{value}" matches several printer models; pass the id))
      end

      private def catalog_model(options : Options, id : String, value : String) : JSON::Any
        model = catalog_models(options).find { |entry| Fields.value(entry, "id") == id }
        return model if model

        raise UsageError.new(%(--model has no printer model "#{value}"))
      end

      private def model_name?(model : JSON::Any, value : String) : Bool
        name = Fields.value(model, "name")
        name ? name.downcase == value.downcase : false
      end

      # The full create payload for a catalog model, before flag overrides.
      private def autofill_model(options : Options, value : String) : Hash(String, String?)
        model = resolve_model(options, value)
        fields = {} of String => String?
        fields["name"] = Fields.value(model, "name") || ""
        fields["custom_name"] = nil
        fields["x_size"] = model_size(model, "x_size")
        fields["y_size"] = model_size(model, "y_size")
        fields["z_size"] = model_size(model, "z_size")
        fields["printer_type"] = model_printer_type(model)
        fields["printer_manufacturer_id"] = model_manufacturer_id(model)
        fields["printer_model_id"] = model_id(model)
        fields["filament_size_id"] = model_filament_size_id(model)
        fields["image_url"] = Fields.text_value(model, "image_url")
        fields
      end

      private def model_printer_type(model : JSON::Any) : String
        value = Fields.text_value(model, "printer_type")
        return "FDM" unless value

        type = case value.upcase
               when "0" then "FDM"
               when "1" then "SLA"
               else          value.upcase
               end
        return type if TYPES.includes?(type)

        raise Error.new(%(the printer model has an unknown printer type "#{value}"))
      end

      private def model_size(model : JSON::Any, field : String) : String
        Fields.text_value(model, field) || "0"
      end

      private def model_manufacturer_id(model : JSON::Any) : String
        Fields.text_value(model, "printer_manufacturer", "id") ||
          Fields.text_value(model, "printer_manufacturer_id") ||
          "0"
      end

      private def model_filament_size_id(model : JSON::Any) : String
        Fields.text_value(model, "filament_size", "id") ||
          Fields.text_value(model, "filament_size_id") ||
          "0"
      end

      private def model_id(model : JSON::Any) : String
        id = Fields.value(model, "id")
        raise Error.new("the printer model has no id") unless id

        id
      end

      # Every printer model in the global catalog, following the id cursor.
      private def catalog_models(options : Options) : Array(JSON::Any)
        records = [] of JSON::Any
        total = 0
        cursor = 0_i64

        loop do
          page = options.client.printer_models(cursor, MAX_PAGE_SIZE)
          total = page.total_count if records.empty?
          records.concat(page.records)
          break if page.records.empty?
          break if page.records.size < MAX_PAGE_SIZE
          break if total > 0 && records.size >= total

          last_id = page.records.last["id"]?.try(&.as_i64?)
          break unless last_id

          cursor = last_id
        end

        records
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
