require "option_parser"

require "../../command"
require "./records"

module Drar
  module CLI
    # Cancels a fulfillment request, optionally archiving it.
    class FulfillmentRequestsCancel < Command
      getter resource : String = "fulfillment-requests"
      getter action : String = "cancel"
      getter summary : String = "Cancel a fulfillment request"
      getter arity : Arity = Arity::One
      getter usage_arguments : String = "<id>"

      def examples : Array(String)
        [
          "drarctl fulfillment-requests cancel 10",
          "drarctl fulfillment-requests cancel 10 --archived",
        ]
      end

      def setup(parser : OptionParser, flags : Flags) : Nil
        flags.on parser, "--archived [=BOOL]", "Archive the fulfillment request (true when passed alone)"
      end

      def run(options : Options, output : IO) : Int32
        id = id_argument(options)
        archived = boolean(options, "archived")
        fields = {} of String => String | Bool
        fields["archived"] = archived unless archived.nil?

        json = options.client.cancel_fulfillment_request(id, fields)
        options.formatter.single output, FulfillmentRequestRecords.record(json)

        EXIT_SUCCESS
      end

      private def boolean(options : Options, name : String) : Bool?
        text = options.flags[name]
        return if text.nil?
        return true if text.empty? || text == "true"
        return false if text == "false"

        raise UsageError.new("--#{name} must be true or false")
      end
    end

    register FulfillmentRequestsCancel.new
  end
end
