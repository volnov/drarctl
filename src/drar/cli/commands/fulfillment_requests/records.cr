require "../../record"
require "../../curator_contacts"
require "../../request_details"

module Drar
  module CLI
    # The curated record the fulfillment-request commands print.
    module FulfillmentRequestRecords
      extend self

      # Curator source fields kept on the record for JSON and markdown.
      CURATOR_KEYS = %w[curators_contact_info curator curator_id contact user]

      def record(json : JSON::Any) : Record
        json = Fields.unwrap(json)
        request = Fields.node(json, "request")
        record = Record{
          "id"      => Fields.value(json, "id"),
          "state"   => Fields.value(json, "state"),
          "request" => Fields.value(json, "request", "id"),
          "product" => product_name(json),
        }
        if variant_value = variant(json)
          record["variant"] = variant_value
        end
        if options_text = RequestDetails.variant_options(request)
          record["options"] = options_text
        end
        record["reserved"] = Fields.value(json, "reserved")
        record["printed"] = Fields.value(json, "printed")
        record["shipped"] = Fields.value(json, "shipped")
        record["created_at"] = Fields.value(json, "created_at")
        record["updated_at"] = Fields.value(json, "updated_at")
        add_curator_fields(record, request)
        RequestDetails.add_description_fields(record, request)
        RequestDetails.add_instruction_fields(record, request)
        RequestDetails.add_fulfillment_reports_field(record, json)
        RequestDetails.add_quality_check_field(record, json, request)
        record
      end

      # Writes one fulfillment request. Text keeps the flat summary and appends
      # curated sections when the payload provides their fields; JSON and
      # markdown keep the structured values.
      def single(
        formatter : Formatter,
        output : IO,
        json : JSON::Any,
        print_specs : Array(JSON::Any) = [] of JSON::Any,
      ) : Nil
        data = Fields.unwrap(json)
        request = Fields.node(data, "request")
        curated = FulfillmentRequestRecords.record(data)
        if stl_files = RequestDetails.stl_files_field(print_specs)
          curated["stl_files"] = stl_files
        end

        if formatter.is_a?(TextFormatter)
          CuratorContacts.drop_fields(curated, request)
          RequestDetails.drop_fields(curated)
          formatter.single output, curated
          color = formatter.as(TextFormatter).color?(output)
          RequestDetails.print_description(output, request, color)
          RequestDetails.print_instructions(output, request, color)
          RequestDetails.print_stl_files(output, print_specs, color)
          CuratorContacts.print_section(output, request, color)
          reports = data.as_h?.try { |hash| hash["fulfillment_reports"]? }
          RequestDetails.print_fulfillment_reports(output, reports, color)
          RequestDetails.print_quality_check(output, data, request, color)
        else
          formatter.single output, curated
        end
      end

      private def add_curator_fields(record : Record, request : JSON::Any?) : Nil
        hash = request.try(&.as_h?)
        return unless hash

        CURATOR_KEYS.each do |key|
          value = hash[key]?
          next unless value

          field = Fields.field(key, value)
          record[key] = field if usable?(field)
        end

        CuratorContacts.add_fallback_fields(record, request)
      end

      private def usable?(field : Field) : Bool
        case field
        when String        then !field.empty?
        when Array(String) then !field.empty?
        else                    false
        end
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
  end
end
