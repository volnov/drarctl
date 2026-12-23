require "../../command"
require "./records"

module Drar
  module CLI
    # Shows every field of one fulfillment report.
    class FulfillmentReportsGet < Command
      getter resource : String = "fulfillment-reports"
      getter action : String = "get"
      getter summary : String = "Get one fulfillment report"
      getter arity : Arity = Arity::One
      getter usage_arguments : String = "<id>"

      def run(options : Options, output : IO) : Int32
        id = id_argument(options)
        json = options.client.fulfillment_report(id)

        FulfillmentReportRecords.single(options.formatter, output, json)

        EXIT_SUCCESS
      end
    end

    register FulfillmentReportsGet.new
  end
end
