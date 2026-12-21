require "../../command"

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
        json = Fields.unwrap(options.client.fulfillment_request(id))

        options.formatter.single output, record(json)

        EXIT_SUCCESS
      end

      private def record(json : JSON::Any) : Record
        record = Record{
          "id"      => Fields.value(json, "id"),
          "state"   => Fields.value(json, "state"),
          "request" => Fields.value(json, "request", "id"),
          "product" => product_name(json),
        }
        if variant_value = variant(json)
          record["variant"] = variant_value
        end
        record["reserved"] = Fields.value(json, "reserved")
        record["printed"] = Fields.value(json, "printed")
        record["shipped"] = Fields.value(json, "shipped")
        record["created_at"] = Fields.value(json, "created_at")
        record["updated_at"] = Fields.value(json, "updated_at")
        record
      end

      private def product_name(json : JSON::Any) : String?
        product = Fields.node(json, "request", "product")
        return unless product

        Fields.product_name(product)
      end

      private def variant(json : JSON::Any) : String?
        product_variant = Fields.node(json, "request", "product_variant")
        return unless product_variant

        Fields.variant(product_variant)
      end
    end

    register FulfillmentRequestsGet.new
  end
end
