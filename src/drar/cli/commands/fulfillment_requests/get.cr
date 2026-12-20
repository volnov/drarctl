require "../../command"

module Drar
  module CLI
    # Shows the useful fields of one fulfillment request.
    class FulfillmentRequestsGet < Command
      getter resource : String = "fulfillment-requests"
      getter action : String = "get"
      getter summary : String = "Get one fulfillment request"
      getter arity : Arity = Arity::One

      def run(options : Options, output : IO) : Int32
        id = options.arguments.first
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

        localized(product, "name_uk", "name", "name_en")
      end

      private def variant(json : JSON::Any) : String?
        product_variant = Fields.node(json, "request", "product_variant")
        return unless product_variant

        sku = localized(product_variant, "sku")
        display = variant_options(product_variant) || variant_name(product_variant) ||
                  localized(product_variant, "slug") || sku
        return unless display

        sku && sku != display ? "#{sku} (#{display})" : display
      end

      private def variant_name(product_variant : JSON::Any) : String?
        localized(product_variant, "name_uk", "name", "name_en")
      end

      private def variant_options(product_variant : JSON::Any) : String?
        options = Fields.node(product_variant, "options").try(&.as_a?)
        return unless options

        pairs = options.compact_map { |option| variant_option(option) }
        pairs.empty? ? nil : pairs.join(", ")
      end

      private def variant_option(option : JSON::Any) : String?
        label = localized(option, "variant_uk", "variant", "variant_en")
        value = localized(option, "value_uk", "value", "value_en")
        return value if label.nil?
        return label if value.nil?

        "#{label}: #{value}"
      end

      private def localized(json : JSON::Any, *keys : String) : String?
        keys.each do |key|
          value = Fields.node(json, key)
          next unless value

          text = plain(value).try(&.presence)
          return text if text
        end
        nil
      end

      private def plain(value : JSON::Any) : String?
        case raw = value.raw
        when String, Bool, Int64, Float64
          raw.to_s
        when Nil, Array(JSON::Any), Hash(String, JSON::Any)
          nil
        end
      end
    end

    register FulfillmentRequestsGet.new
  end
end
