require "../../command"

module Drar
  module CLI
    # Shows every field of one fulfillment request.
    class FulfillmentRequestsGet < Command
      getter resource : String = "fulfillment-requests"
      getter action : String = "get"
      getter summary : String = "Get one fulfillment request"
      getter arity : Arity = Arity::One

      def run(options : Options, output : IO) : Int32
        id = options.arguments.first
        json = options.client.fulfillment_request(id)

        options.formatter.single output, Fields.record(Fields.unwrap(json))

        EXIT_SUCCESS
      end
    end

    register FulfillmentRequestsGet.new
  end
end
