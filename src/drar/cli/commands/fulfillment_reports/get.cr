require "../../command"

module Drar
  module CLI
    # Shows every field of one fulfillment report.
    class FulfillmentReportsGet < Command
      getter resource : String = "fulfillment-reports"
      getter action : String = "get"
      getter summary : String = "Get one fulfillment report"
      getter arity : Arity = Arity::One

      def run(options : Options, output : IO) : Int32
        id = options.arguments.first
        json = options.client.fulfillment_report(id)

        options.formatter.single output, Fields.record(Fields.unwrap(json))

        EXIT_SUCCESS
      end
    end

    register FulfillmentReportsGet.new
  end
end
