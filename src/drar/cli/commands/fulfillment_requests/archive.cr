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

      # What a 404 from the archive endpoint can mean.
      NOT_FOUND_HINT = "hint: the API answers 404 when the fulfillment request is missing or belongs to " \
                       "another account, or when the session lacks the manage:requests scope; " \
                       "check 'drarctl auth me' and run 'drarctl auth login' to sign in again"

      def examples : Array(String)
        [
          "drarctl fulfillment-requests archive 10",
        ]
      end

      def run(options : Options, output : IO) : Int32
        id = id_argument(options)
        json = explain_not_found(NOT_FOUND_HINT) { options.client.archive_fulfillment_request(id) }
        FulfillmentRequestRecords.single(options.client, options.formatter, output, json)

        EXIT_SUCCESS
      end
    end

    register FulfillmentRequestsArchive.new
  end
end
