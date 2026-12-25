require "../../command"
require "./records"

module Drar
  module CLI
    # Shows the useful fields of one fulfillment request.
    class FulfillmentRequestsGet < Command
      getter resource : String = "fulfillment-requests"
      getter action : String = "get"
      getter summary : String = "Get one fulfillment request"
      getter arity : Arity = Arity::One
      getter usage_arguments : String = "<id>"

      def run(options : Options, output : IO) : Int32
        id = id_argument(options)
        json = options.client.fulfillment_request(id)

        FulfillmentRequestRecords.single(options.client, options.formatter, output, json)

        EXIT_SUCCESS
      end
    end

    register FulfillmentRequestsGet.new
  end
end
