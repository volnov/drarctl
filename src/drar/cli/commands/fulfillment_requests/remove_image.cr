require "../../command"

module Drar
  module CLI
    # Removes one quality check attachment from a fulfillment request.
    class FulfillmentRequestsRemoveImage < Command
      getter resource : String = "fulfillment-requests"
      getter action : String = "remove-image"
      getter summary : String = "Remove a quality check image from a fulfillment request"
      getter arity : Arity = Arity::One
      getter usage_arguments : String = "<attachment-id>"

      def examples : Array(String)
        [
          "drarctl fulfillment-requests remove-image 31",
        ]
      end

      def run(options : Options, output : IO) : Int32
        id = id_argument(options)
        options.client.delete_attachment(id)
        options.formatter.single output, Record{"id" => id}

        EXIT_SUCCESS
      end
    end

    register FulfillmentRequestsRemoveImage.new
  end
end
