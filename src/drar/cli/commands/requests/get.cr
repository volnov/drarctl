require "../../command"

module Drar
  module CLI
    # Shows every field of one request.
    class RequestsGet < Command
      getter resource : String = "requests"
      getter action : String = "get"
      getter summary : String = "Get one request"
      getter arity : Arity = Arity::One
      getter usage_arguments : String = "<id>"

      PRINT_SPEC_DETAIL_FIELDS = %w[
        print_weight supports color filament_type_ids nozzle_diameters
        layer_height infill bottom_layers top_layers wall_lines_count
        model_height model_length model_width print_time resolution
        optimized post_processing_enabled post_processing_uk
        post_processing_en product_infill_type_id supports_weight
      ]

      # Filament type names from drar-api `FilamentType::SEED_DATA`.
      FILAMENT_TYPES = {
         1_i64 => "PLA",
         2_i64 => "ABS",
         3_i64 => "PETG",
         5_i64 => "TPU",
         8_i64 => "NYLON",
         9_i64 => "ABS-Like",
        10_i64 => "Standard",
        11_i64 => "Standard +",
        12_i64 => "Tough",
        13_i64 => "High Dimension",
        14_i64 => "Nylon-like",
        15_i64 => "Rubber-like",
        16_i64 => "High-Temp",
        17_i64 => "LW-PLA",
      }

      def run(options : Options, output : IO) : Int32
        id = id_argument(options)
        api_spec_entries = fetch_print_specs(options.client, id)
        json = options.client.request(id)
        data = Fields.unwrap(json)
        record = Fields.record(data)

        text_output = options.formatter.is_a?(TextFormatter)

        product_name = Fields.value(data, "product", "name") ||
                       Fields.value(data, "product", "name_uk") ||
                       Fields.value(data, "product", "name_en")
        record["product"] = product_name if product_name

        record.delete("highlighted")
        record.delete("request_key")
        record.delete("plastic_return")
        record.delete("address_id")
        record.delete("description")
        record.delete("color")

        prepare_product_variant(record, data)

        print_spec_entries = resolve_print_specs(record, data, text_output, api_spec_entries)

        location = data.as_h?.try { |hash| hash["location"]? }
        country = data.as_h?.try { |hash| hash["country"]? }
        print_details = data.as_h?.try { |hash| hash["print_details"]? }

        record.delete("location") if text_output
        record.delete("country") if text_output && location
        record.delete("address")
        record.delete("print_details") if text_output
        if text_output
          record.delete("product")
          record.delete("product_variant")
          record.delete("pressman_images")
          record.delete("plastic_return")
          record.delete("printed")
          record.delete("reserved")
          record.delete("shipped")
        end

        options.formatter.single output, record unless text_output

        if text_output
          color = options.formatter.as(TextFormatter).color?(output)
          print_record_with_product_section(output, options.formatter, record, data, product_name, color)
          print_text_sections(output, print_spec_entries, location, country, print_details, color)
          print_progress_section(output, data, color)
        end

        EXIT_SUCCESS
      end

      private def print_record_with_product_section(output : IO, formatter : Formatter, record : Record, data : JSON::Any, product_name : String?, color : Bool) : Nil
        unless priority_index = record.keys.index("priority")
          formatter.single output, record
          print_product_section(output, data, product_name, color)
          return
        end

        before = Record.new
        descriptions = Record.new
        after = Record.new
        always_available : Tuple(String, Field)? = nil

        record.each_with_index do |(key, value), index|
          if index <= priority_index
            before[key] = value
          elsif key.starts_with?("description_")
            descriptions[key] = value
          elsif key == "always_available"
            always_available = {key, value}
          else
            after[key] = value
          end
        end

        formatter.single output, before
        print_product_section(output, data, product_name, color)

        tail = Record.new
        descriptions.each { |key, value| tail[key] = value }
        if always = always_available
          tail[always[0]] = always[1]
        end
        after.each { |key, value| tail[key] = value }
        formatter.single output, tail
      end

      private def print_product_section(output : IO, data : JSON::Any, product_name : String?, color : Bool) : Nil
        entries = [] of Tuple(String, String)
        entries << {"name", product_name} if product_name

        variant_sku = Fields.value(data, "product_variant", "sku")
        variant_slug = Fields.value(data, "product_variant", "slug")
        add_product_variant(entries, variant_sku, variant_slug)

        images = data.as_h?.try { |hash| hash["pressman_images"]? }
        add_pressman_images(entries, images)

        return if entries.empty?

        output.puts section_title("product", color)
        width = entries.max_of { |entry_key, _| entry_key.size }
        entries.each do |entry_key, entry_value|
          styled_key = color ? "#{TextFormatter::KEY}#{entry_key}#{TextFormatter::RESET}" : entry_key
          output.puts "  #{TextFormatter.new.ljust_visible(styled_key, width)}  #{entry_value}"
        end
      end

      private def add_product_variant(entries : Array(Tuple(String, String)), variant_sku : String?, variant_slug : String?) : Nil
        variant = if variant_sku && variant_slug
                    "#{variant_sku} (#{variant_slug})"
                  elsif variant_sku || variant_slug
                    variant_sku || variant_slug
                  end
        entries << {"variant", variant} if variant
      end

      private def add_pressman_images(entries : Array(Tuple(String, String)), images : JSON::Any?) : Nil
        return unless images

        filenames = images.as_a?.try { |array| array.compact_map { |entry| entry.as_h?.try(&.["filename"]?.try(&.as_s?)) } } || [] of String
        value = filenames.empty? ? "#{images.as_a?.try(&.size) || 0} images" : filenames.join(", ")
        entries << {"pressman_images", value}
      end

      private def print_progress_section(output : IO, data : JSON::Any, color : Bool) : Nil
        entries = [] of Tuple(String, String)
        {"printed", "reserved", "shipped"}.each do |key|
          value = Fields.value(data, key)
          entries << {key, value} if value
        end
        return if entries.empty?

        title = section_title("progress", color)
        output.puts title
        width = entries.max_of { |entry_key, _| entry_key.size }
        entries.each do |entry_key, value|
          styled_key = color ? "#{TextFormatter::KEY}#{entry_key}#{TextFormatter::RESET}" : entry_key
          output.puts "  #{TextFormatter.new.ljust_visible(styled_key, width)}  #{value}"
        end
      end

      private def print_text_sections(output : IO, print_spec_entries : Array(JSON::Any), location : JSON::Any?, country : JSON::Any?, print_details : JSON::Any?, color : Bool) : Nil
        print_location(output, location, country, color) if location
        print_section(output, "print_details", print_details, color) if print_details
        print_print_specs(output, print_spec_entries, color) unless print_spec_entries.empty?
      end

      private def resolve_print_specs(record : Record, data : JSON::Any, text_output : Bool, api_entries : Array(JSON::Any)) : Array(JSON::Any)
        entries = api_entries
        entries = detail_print_specs(data) if entries.empty?
        entries = entries.select { |entry| !Fields.print_spec_parts(entry).nil? }
        record.delete("product_print_specs")

        formatted = Fields.print_specs(entries)
        if text_output || formatted.empty?
          record.delete("print_specs")
        else
          record["print_specs"] = formatted
        end
        entries
      end

      private def detail_print_specs(data : JSON::Any) : Array(JSON::Any)
        specs = data.as_h?.try { |hash| hash["product_print_specs"]? }
        specs.try(&.as_a?) || [] of JSON::Any
      end

      private def fetch_print_specs(client : Client, id : String?) : Array(JSON::Any)
        return [] of JSON::Any unless id

        page = client.request_print_specs(id)
        page.records
      rescue Drar::Error
        [] of JSON::Any
      end

      private def prepare_product_variant(record : Record, data : JSON::Any) : Nil
        variant_sku = Fields.value(data, "product_variant", "sku")
        variant_slug = Fields.value(data, "product_variant", "slug")
        if variant_sku && variant_slug
          record["product_variant"] = "#{variant_sku} (#{variant_slug})"
        elsif variant_sku || variant_slug
          record["product_variant"] = variant_sku || variant_slug
        else
          record.delete("product_variant")
        end
      end

      private def print_print_specs(output : IO, entries : Array(JSON::Any), color : Bool) : Nil
        output.puts section_title("print_specs", color)
        entries.each { |entry| print_print_spec(output, entry, color) }
      end

      private def print_print_spec(output : IO, entry : JSON::Any, color : Bool) : Nil
        parts = Fields.print_spec_parts(entry)
        return unless parts

        output.puts "  - #{styled_label("name", color)}: #{parts[:label]}"
        quantity = parts[:quantity]
        suffix = quantity ? " #{quantity}" : ""
        output.puts "    #{styled_label("quantity", color)}:#{suffix}"
        output.puts "    #{styled_label("print_details", color)}:"
        hash = entry.as_h?
        return unless hash

        PRINT_SPEC_DETAIL_FIELDS.each do |field|
          value = spec_detail_value(field, hash[field]?)
          next unless value

          styled = color ? TextFormatter.new.style_cell(field, value) : value
          output.puts "      #{styled_label(field, color)}: #{styled}"
        end
      end

      private def styled_label(label : String, color : Bool) : String
        color ? "#{TextFormatter::KEY}#{label}#{TextFormatter::RESET}" : label
      end

      private def spec_detail_value(field : String, value : JSON::Any?) : String?
        return unless value

        text = if array = value.as_a?
                 if field == "filament_type_ids"
                   array.map { |item| filament_type_name(item) }.join(", ")
                 else
                   array.compact_map { |item| Fields.scalar(item) || item.to_json }.join(", ")
                 end
               else
                 Fields.scalar(value) || value.to_json
               end
        text = sanitize_html(text) if field == "post_processing_uk" || field == "post_processing_en"
        text unless text.empty?
      end

      private def sanitize_html(text : String) : String
        text.gsub(/<[^>]*>/, "").gsub(/&nbsp;/i, " ").strip
      end

      private def print_section(output : IO, title : String, value : JSON::Any, color : Bool) : Nil
        output.puts section_title(title, color)

        hash = value.as_h?
        return unless hash

        width = hash.keys.max_of(&.size)
        formatter = TextFormatter.new
        hash.each do |entry_key, entry_value|
          text = styled_section_value(entry_key, entry_value, formatter, color)
          styled_key = color ? "#{TextFormatter::KEY}#{entry_key}#{TextFormatter::RESET}" : entry_key
          output.puts "  #{formatter.ljust_visible(styled_key, width)}  #{text}"
        end
      end

      private def section_title(title : String, color : Bool) : String
        color ? "#{TextFormatter::BOLD}#{title}#{TextFormatter::RESET}" : title
      end

      private def styled_section_value(entry_key : String, entry_value : JSON::Any, formatter : TextFormatter, color : Bool) : String
        if entry_key == "filament_type_ids" && (array = entry_value.as_a?)
          return array.map do |item|
            name = filament_type_name(item)
            color ? formatter.style_cell(entry_key, name) : name
          end.join(", ")
        end

        if array = entry_value.as_a?
          return array.compact_map do |item|
            text = Fields.scalar(item) || item.to_json
            color ? formatter.style_cell(entry_key, text) : text
          end.join(", ")
        end

        text = Fields.scalar(entry_value) || entry_value.to_json
        color ? formatter.style_cell(entry_key, text) : text
      end

      private def filament_type_name(item : JSON::Any) : String
        id = item.as_i64? || item.as_s?.try(&.to_i64?)
        if id
          return FILAMENT_TYPES[id]? || id.to_s
        end

        Fields.scalar(item) || item.to_json
      end

      private def print_location(output : IO, location : JSON::Any, country : JSON::Any?, color : Bool) : Nil
        output.puts section_title("location", color)

        entries = location_entries(location, country)
        return if entries.empty?

        width = entries.max_of { |entry_key, _| entry_key.size }
        formatter = TextFormatter.new
        entries.each do |entry_key, value|
          text = Fields.scalar(value) || value.to_json
          styled_key = color ? "#{TextFormatter::KEY}#{entry_key}#{TextFormatter::RESET}" : entry_key
          output.puts "  #{formatter.ljust_visible(styled_key, width)}  #{text}"
        end
      end

      private def location_entries(location : JSON::Any, country : JSON::Any?) : Array(Tuple(String, JSON::Any))
        entries = [] of Tuple(String, JSON::Any)
        location.as_h?.try &.each { |key, value| entries << {key, value} }
        entries << {"country", country} if country
        entries
      end
    end

    register RequestsGet.new
  end
end
