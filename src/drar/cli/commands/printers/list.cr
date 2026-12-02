require "../../command"

module Drar
  module CLI
    # Lists the printers registered on the account.
    #
    # `GET /api/user_printers` answers with every printer in one array, so there
    # is no page to ask for; `--page` and `--per-page` would be a lie.
    class PrintersList < Command
      getter resource : String = "printers"
      getter action : String = "list"
      getter summary : String = "List the printers registered on the account"

      # What the API calls each printer type, by its number.
      TYPES = {"0" => "FDM", "1" => "SLA"}

      def run(options : Options, output : IO) : Int32
        records = options.client.printers.map do |json|
          Record{
            "id"         => Fields.value(json, "id"),
            "name"       => name(json),
            "model"      => Fields.value(json, "printer_model", "name"),
            "type"       => printer_type(json),
            "status"     => Fields.value(json, "status"),
            "moderation" => Fields.value(json, "moderation_state"),
          }
        end

        options.formatter.list output, records

        EXIT_SUCCESS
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
