require "../../command"

module Drar
  module CLI
    # Removes one quality check attachment from a fulfillment request.
    class FulfillmentRequestsRemove < Command
      getter resource : String = "fulfillment-requests"
      getter action : String = "remove"
      getter summary : String = "Remove an uploaded quality check attachment from a fulfillment request"
      getter arity : Arity = Arity::One
      getter usage_arguments : String = "<attachment-id>"

      def examples : Array(String)
        [
          "drarctl fulfillment-requests remove 31",
        ]
      end

      def run(options : Options, output : IO) : Int32
        id = id_argument(options)
        options.client.delete_attachment(id)
        options.formatter.single output, Record{"id" => id}

        EXIT_SUCCESS
      end
    end

    register FulfillmentRequestsRemove.new
  end
end
