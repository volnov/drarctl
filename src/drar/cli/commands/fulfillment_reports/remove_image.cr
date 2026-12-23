require "../../command"

module Drar
  module CLI
    # Removes one image attachment from a fulfillment report.
    class FulfillmentReportsRemoveImage < Command
      getter resource : String = "fulfillment-reports"
      getter action : String = "remove-image"
      getter summary : String = "Remove an image from a fulfillment report"
      getter arity : Arity = Arity::One
      getter usage_arguments : String = "<attachment-id>"

      def examples : Array(String)
        [
          "drarctl fulfillment-reports remove-image 31",
        ]
      end

      def run(options : Options, output : IO) : Int32
        id = id_argument(options)
        options.client.delete_attachment(id)
        options.formatter.single output, Record{"id" => id}

        EXIT_SUCCESS
      end
    end

    register FulfillmentReportsRemoveImage.new
  end
end
