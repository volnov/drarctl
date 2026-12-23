require "../../command"
require "./records"

module Drar
  module CLI
    # Archives one of the account's fulfillment requests.
    class FulfillmentRequestsArchive < Command
      getter resource : String = "fulfillment-requests"
      getter action : String = "archive"
      getter summary : String = "Archive a fulfillment request"
      getter arity : Arity = Arity::One
      getter usage_arguments : String = "<id>"

      def examples : Array(String)
        [
          "drarctl fulfillment-requests archive 10",
        ]
      end

      def run(options : Options, output : IO) : Int32
        id = id_argument(options)
        json = options.client.archive_fulfillment_request(id)
        options.formatter.single output, FulfillmentRequestRecords.record(json)

        EXIT_SUCCESS
      end
    end

    register FulfillmentRequestsArchive.new
  end
end
