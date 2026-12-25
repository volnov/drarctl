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
        print_specs = print_specs_for(options.client, json)

        FulfillmentRequestRecords.single(options.formatter, output, json, print_specs)

        EXIT_SUCCESS
      end

      private def print_specs_for(client : Client, json : JSON::Any) : Array(JSON::Any)
        data = Fields.unwrap(json)
        request = Fields.node(data, "request")
        return [] of JSON::Any unless request
        return [] of JSON::Any unless Fields.text_field(request, "type") == "print"

        request_id = Fields.text_field(request, "id")
        return [] of JSON::Any unless request_id

        client.request_print_specs(request_id).records
      rescue ex : UnauthorizedError
        raise ex
      rescue ClientError
        [] of JSON::Any
      end
    end

    register FulfillmentRequestsGet.new
  end
end
