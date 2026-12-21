require "../../list_command"

module Drar
  module CLI
    # Lists the printers registered on the account.
    #
    # `GET /api/user_printers` answers with every printer in one array, so there
    # is no page to ask for; `--page` would be a lie.
    class PrintersList < ListCommand
      getter resource : String = "printers"
      getter action : String = "list"
      getter summary : String = "List the printers registered on the account"

      def examples : Array(String)
        [
          "drarctl printers list",
          "drarctl printers list --web",
        ]
      end

      def web_path(options : Options) : String
        "/profile/equipment/printers"
      end

      # What the API calls each printer type, by its number.
      TYPES = {"0" => "FDM", "1" => "SLA"}

      def sortable_fields : Array(String)?
        %w[id name model manufacturer type size status]
      end

      def validate(options : Options) : Nil
        limit(options)
        choice(options, "status", PRINTER_STATUSES)
        choice(options, "type", PRINTER_TYPES)
        text(options, "manufacturer")
      end

      def setup(parser : OptionParser, flags : Flags) : Nil
        setup_output parser, flags
        setup_search parser, flags
        flags.on parser, "--status=STATUS", "Filter by status (#{PRINTER_STATUSES.join(", ")})"
        flags.on parser, "--type=TYPE", "Filter by printer type (#{PRINTER_TYPES.join(" or ")})"
        flags.on parser, "--manufacturer=NAME", "Filter by manufacturer name"
        flags.on parser, "--limit=N", "Number of records to show (default 30)"
      end

      def records_for(options : Options) : Array(Record)
        records = options.client.printers.map do |json|
          size = [Fields.value(json, "x_size"), Fields.value(json, "y_size"), Fields.value(json, "z_size")].compact
          Record{
            "id"           => Fields.value(json, "id"),
            "name"         => name(json),
            "model"        => Fields.value(json, "printer_model", "name") || "Other",
            "manufacturer" => Fields.value(json, "printer_manufacturer", "name"),
            "type"         => printer_type(json),
            "size"         => size.empty? ? nil : size.join("x"),
            "status"       => Fields.value(json, "status"),
          }
        end
        if status = (options.flags.set?("status") ? options.flags["status"] : nil)
          records = records.select { |r| r["status"]?.to_s.downcase == status.downcase }
        end
        if ptype = (options.flags.set?("type") ? options.flags["type"] : nil)
          records = records.select { |r| r["type"]?.to_s.downcase == ptype.downcase }
        end
        if mname = (options.flags.set?("manufacturer") ? options.flags["manufacturer"] : nil)
          records = records.select { |r| r["manufacturer"]?.to_s.downcase == mname.downcase }
        end
        records = narrow(records, options)
        remember_total(records.size)
        records.first(limit(options))
      end

      private def limit(options : Options) : Int32
        optional_positive(options, "limit") || DEFAULT_LIMIT
      end

      # The label the account gave the printer, or its catalog name.
      private def name(json : JSON::Any) : String?
        Fields.value(json, "custom_name").try(&.presence) || Fields.value(json, "name")
      end

      private def printer_type(json : JSON::Any) : String?
        value = Fields.value(json, "printer_type")
        value.try { |type| TYPES[type]? } || value
      end
    end

    register PrintersList.new
  end
end
