require "./record"
require "./curator_contacts"
require "./formatters/text"
require "./formatters/markdown"
require "./sectioned_view"

module Drar
  module CLI
    # Request-level description, product instructions, variant options and
    # quality check state shared by the curated request views.
    module RequestDetails
      extend self

      DESCRIPTION_KEYS = %w[description_uk description_en]
      INSTRUCTION_KEYS = %w[
        pressman_instruction_files audio_instruction_file_for_pressman
        audio_pressman_instruction_file
      ]

      # The print spec detail fields shown under each spec, in reading order.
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

      # The readable request description: Ukrainian when it has visible text,
      # then English. Legacy `description` is never used.
      def description_text(request : JSON::Any?) : String?
        hash = request.try(&.as_h?)
        return unless hash

        DESCRIPTION_KEYS.each do |key|
          value = hash[key]?
          next unless value
          raw = Fields.text(value)
          next unless raw
          text = CuratorContacts.plain_text(raw)
          return text unless text.empty?
        end
        nil
      end

      # The `label: value` pairs of the request's product variant options.
      def variant_options(request : JSON::Any?) : String?
        return unless request
        variant = Fields.node(request, "product_variant")
        return unless variant

        Fields.variant_options_text(variant)
      end

      # The product instruction files as blocks of filename/url entries.
      def instruction_blocks(request : JSON::Any?) : Array(Array(Tuple(String, String)))
        product = product_node(request)
        hash = product.try(&.as_h?)
        return [] of Array(Tuple(String, String)) unless hash

        blocks = [] of Array(Tuple(String, String))
        if files = hash["pressman_instruction_files"]?
          if array = files.as_a?
            array.each do |item|
              if block = instruction_block(item) || audio_block(item)
                blocks << block unless blocks.includes?(block)
              end
            end
          end
        end
        %w[audio_instruction_file_for_pressman audio_pressman_instruction_file].each do |key|
          value = hash[key]?
          next unless value
          block = instruction_block(value) || audio_block(value)
          blocks << block if block && !blocks.includes?(block)
        end
        blocks
      end

      # Adds the request description fields to a curated record for JSON and
      # markdown, skipping blank HTML.
      def add_description_fields(record : Record, request : JSON::Any?) : Nil
        hash = request.try(&.as_h?)
        return unless hash

        DESCRIPTION_KEYS.each do |key|
          value = hash[key]?
          next unless value
          raw = Fields.text(value)
          next unless raw
          next if CuratorContacts.plain_text(raw).empty?
          record[key] = raw
        end
      end

      # Adds the product instruction fields to a curated record for JSON and
      # markdown.
      def add_instruction_fields(record : Record, request : JSON::Any?) : Nil
        product = product_node(request)
        hash = product.try(&.as_h?)
        return unless hash

        INSTRUCTION_KEYS.each do |key|
          value = hash[key]?
          next unless value
          field = Fields.field(key, value)
          record[key] = field if usable?(field)
        end
      end

      # Adds the resolved quality check result and comment to a curated record
      # for JSON and markdown, preferring the top-level fields over the nested
      # request and skipping missing or blank values.
      def add_quality_check_field(record : Record, data : JSON::Any, request : JSON::Any?) : Nil
        value = quality_check_value(data, request)
        state = quality_check_state(value)
        return unless state

        record["quality_check_passed"] = Fields.field("quality_check_passed", JSON::Any.new(state == "passed"))
        comment = quality_check_comment(data, request)
        record["quality_check_comment"] = comment if comment
      end

      # The report table columns shown in markdown, in reading order.
      REPORT_TABLE_COLUMNS = %w[
        id code quantity_sent quality quality_notes status
        ttn ttn_status shipping_method fulfillment_request_comment
        weight product_print_weight images_count pressman_quantity_sent
        created_at updated_at
      ]

      # Adds the shipping reports with their tracking entries to a curated
      # record for JSON and markdown.
      def add_fulfillment_reports_field(record : Record, data : JSON::Any) : Nil
        value = data.as_h?.try { |entries| entries["fulfillment_reports"]? }
        return unless value

        add_fulfillment_reports_value(record, value)
      end

      # Adds the resolved shipping reports to a curated record.
      def add_fulfillment_reports_field(record : Record, reports : Array(JSON::Any)) : Nil
        return if reports.empty?

        add_fulfillment_reports_value(record, JSON::Any.new(reports))
      end

      private def add_fulfillment_reports_value(record : Record, value : JSON::Any) : Nil
        field = Fields.field("fulfillment_reports", value)
        record["fulfillment_reports"] = field if usable?(field)
      end

      # The print specs that carry STL files, as compact JSON objects for JSON
      # and markdown.
      def stl_files_field(entries : Array(JSON::Any)) : Field?
        files = [] of String
        entries.each do |entry|
          hash = entry.as_h?
          next unless hash

          filename = Fields.text_field(entry, "stl_filename")
          url = Fields.text_field(entry, "stl_file_url")
          next unless filename || url

          fields = {} of String => JSON::Any
          fields["stl_filename"] = JSON::Any.new(filename) if filename
          fields["stl_file_url"] = JSON::Any.new(url) if url
          if updated = Fields.text_field(entry, "stl_file_updated_at")
            fields["stl_file_updated_at"] = JSON::Any.new(updated)
          end
          files << JSON::Any.new(fields).to_json
        end
        files.empty? ? nil : files
      end

      # The detail keys leave the flat text table and read as sections.
      def drop_fields(record : Record) : Nil
        keys = DESCRIPTION_KEYS + INSTRUCTION_KEYS + %w[quality_check_passed quality_check_comment fulfillment_reports stl_files print_specs]
        keys.each { |key| record.delete(key) }
      end

      # Writes the request `description` section when the text is not blank.
      def print_description(output : IO, request : JSON::Any?, color : Bool) : Nil
        text = description_text(request)
        return unless text

        output.puts heading("description", color)
        text.split('\n').each { |line| output.puts "  #{line}" }
      end

      # Writes the product `instructions` section when instruction files exist.
      def print_instructions(output : IO, request : JSON::Any?, color : Bool) : Nil
        blocks = instruction_blocks(request)
        return if blocks.empty?

        output.puts heading("instructions", color)
        formatter = TextFormatter.new
        blocks.each { |entries| print_block(output, entries, formatter, color) }
      end

      # Writes the `stl_files` section for print specs that carry STL files.
      def print_stl_files(output : IO, entries : Array(JSON::Any), color : Bool) : Nil
        blocks = stl_blocks(entries)
        return if blocks.empty?

        output.puts heading("stl_files", color)
        formatter = TextFormatter.new
        blocks.each { |block| print_block(output, block, formatter, color) }
      end

      # Writes the `print_specs` section: one indented block per spec with its
      # name, quantity, optional STL lines and print details.
      def print_print_specs(output : IO, entries : Array(JSON::Any), color : Bool) : Nil
        print_entries = entries.select do |entry|
          !Fields.print_spec_parts(entry).nil? || has_stl_fields?(entry)
        end
        return if print_entries.empty?

        output.puts heading("print_specs", color)
        print_entries.each { |entry| print_print_spec(output, entry, color) }
      end

      # The display name of a filament type id or raw value.
      def filament_type_name(item : JSON::Any) : String
        id = item.as_i64? || item.as_s?.try(&.to_i64?)
        if id
          return FILAMENT_TYPES[id]? || id.to_s
        end

        Fields.scalar(item) || item.to_json
      end

      # Keeps the useful fields of each related report: scalar values and
      # tracking entries, dropping unrelated nested payload sections.
      def curate_fulfillment_reports(reports : Array(JSON::Any)) : Array(JSON::Any)
        reports.compact_map do |report|
          hash = report.as_h?
          next unless hash

          fields = {} of String => JSON::Any
          hash.each do |name, value|
            if name == "tracking_entries"
              fields[name] = value if tracking_entries_text(value)
            elsif report_value_text(name, value)
              fields[name] = value
            end
          end
          fields.empty? ? nil : JSON::Any.new(fields)
        end
      end

      # Writes the `fulfillment_reports` section with shipping and tracking
      # details, omitted when there are no reports.
      def print_fulfillment_reports(output : IO, reports : JSON::Any?, color : Bool) : Nil
        entries = reports.try(&.as_a?)
        return unless entries

        formatter = TextFormatter.new
        filtered = entries.select do |entry|
          !entry.as_h?.nil? && !SectionedView.lines(entry, 2, "fulfillment_reports", formatter, color).empty?
        end
        return if filtered.empty?

        SectionedView.section output, "fulfillment_reports", JSON::Any.new(filtered), 0, formatter, color
      end

      # Writes the `fulfillment_reports` section for already resolved reports.
      def print_fulfillment_reports(output : IO, reports : Array(JSON::Any), color : Bool) : Nil
        return if reports.empty?

        print_fulfillment_reports(output, JSON::Any.new(reports), color)
      end

      # A compact readable summary of each report for the main markdown table.
      def fulfillment_report_summaries(reports : Array(JSON::Any)) : Array(String)
        reports.compact_map do |report|
          hash = report.as_h?
          next unless hash

          parts = [] of String
          if id = report_value_text("id", hash["id"]?)
            parts << "id #{id}"
          end
          if code = report_value_text("code", hash["code"]?)
            parts << code
          end
          if quantity = report_value_text("quantity_sent", hash["quantity_sent"]?)
            parts << "#{quantity} sent"
          end
          if quality = report_value_text("quality", hash["quality"]?)
            parts << quality
          end
          if ttn = report_value_text("ttn", hash["ttn"]?)
            parts << "ttn #{ttn}"
          end
          if shipping = report_value_text("shipping_method", hash["shipping_method"]?)
            parts << shipping
          end
          if created = report_value_text("created_at", hash["created_at"]?)
            parts << created
          end
          parts.join(" ") unless parts.empty?
        end
      end

      # Writes a readable markdown table of the related reports after the
      # curated record table.
      def print_markdown_fulfillment_reports(
        output : IO,
        reports : Array(JSON::Any),
        formatter : MarkdownFormatter,
      ) : Nil
        entries = reports.compact_map(&.as_h?)
        columns = report_table_columns(entries)
        return if entries.empty? || columns.empty?

        records = entries.map do |hash|
          record = Record.new
          columns.each do |name|
            record[name] = if name == "tracking_entries"
                             tracking_entries_text(hash[name]?)
                           else
                             report_value_text(name, hash[name]?)
                           end
          end
          record
        end

        output.puts
        output.puts "## fulfillment_reports"
        output.puts
        formatter.list output, records
      end

      private def report_table_columns(entries : Array(Hash(String, JSON::Any))) : Array(String)
        columns = [] of String
        REPORT_TABLE_COLUMNS.each do |name|
          columns << name if entries.any? { |hash| report_value_text(name, hash[name]?) }
        end
        entries.each do |hash|
          hash.each_key do |name|
            next if REPORT_TABLE_COLUMNS.includes?(name) || name == "tracking_entries"
            next unless report_value_text(name, hash[name]?)
            columns << name unless columns.includes?(name)
          end
        end
        if entries.any? { |hash| tracking_entries_text(hash["tracking_entries"]?) }
          columns << "tracking_entries"
        end
        columns
      end

      private def report_value_text(name : String, value : JSON::Any?) : String?
        return unless value
        return if !value.as_h?.nil? || !value.as_a?.nil?

        text = Fields.at(name, value) || Fields.scalar(value)
        text.presence
      end

      private def tracking_entries_text(value : JSON::Any?) : String?
        array = value.try(&.as_a?)
        return unless array

        entries = array.compact_map do |entry|
          hash = entry.as_h?
          next unless hash

          pairs = hash.compact_map do |key, item|
            text = report_value_text(key, item)
            text ? "#{key}: #{text}" : nil
          end
          pairs.empty? ? nil : pairs.join(", ")
        end
        entries.empty? ? nil : entries.join("; ")
      end

      # Writes the `quality_check` notice when the check was not passed, or
      # both passed and not passed when *show_passed* is set.
      def print_quality_check(
        output : IO,
        data : JSON::Any,
        request : JSON::Any?,
        color : Bool,
        show_passed : Bool = false,
      ) : Nil
        value = quality_check_value(data, request)
        state = quality_check_state(value)
        return unless state
        return if state == "passed" && !show_passed

        output.puts heading("quality_check", color)
        output.puts "  #{state}"
        if comment = quality_check_comment(data, request)
          output.puts "  comment: #{comment}"
        end
      end

      def quality_check_state(value : JSON::Any?) : String?
        return unless value

        case value.raw
        when Bool then value.as_bool ? "passed" : "not passed"
        when String
          case value.as_s.strip.downcase
          when "true"  then "passed"
          when "false" then "not passed"
          end
        end
      end

      def quality_check_comment(data : JSON::Any, request : JSON::Any?) : String?
        value = data.as_h?.try { |hash| hash["quality_check_comment"]? }
        if text = value ? Fields.text(value) : nil
          return text
        end
        nested = request.try(&.as_h?).try { |hash| hash["quality_check_comment"]? }
        nested.try { |item| Fields.text(item) }
      end

      def quality_check_value(data : JSON::Any, request : JSON::Any?) : JSON::Any?
        hash = data.as_h?
        if hash
          value = hash["quality_check_passed"]?
          return value if quality_check_state(value)
        end
        value = request.try(&.as_h?).try { |entries| entries["quality_check_passed"]? }
        quality_check_state(value) ? value : nil
      end

      def has_stl_fields?(entry : JSON::Any) : Bool
        !Fields.text_field(entry, "stl_filename").nil? || !Fields.text_field(entry, "stl_file_url").nil?
      end

      private def product_node(request : JSON::Any?) : JSON::Any?
        request.try(&.as_h?).try { |entries| entries["product"]? }
      end

      private def stl_blocks(entries : Array(JSON::Any)) : Array(Array(Tuple(String, String)))
        blocks = [] of Array(Tuple(String, String))
        entries.each do |entry|
          hash = entry.as_h?
          next unless hash

          block = [] of Tuple(String, String)
          {"stl_filename", "stl_file_url", "stl_file_updated_at"}.each do |key|
            text = Fields.text_field(entry, key)
            block << {key, text} if text
          end
          blocks << block unless block.empty?
        end
        blocks
      end

      private def instruction_block(value : JSON::Any) : Array(Tuple(String, String))?
        hash = value.as_h?
        return unless hash

        entries = [] of Tuple(String, String)
        {"filename", "url"}.each do |key|
          text = Fields.text_field(value, key)
          entries << {key, text} if text
        end
        entries.empty? ? nil : entries
      end

      private def audio_block(value : JSON::Any) : Array(Tuple(String, String))?
        url = Fields.text(value)
        return unless url

        entries = [] of Tuple(String, String)
        entries << {"filename", url.split('/').last? || url}
        entries << {"url", url}
        entries
      end

      private def usable?(field : Field) : Bool
        case field
        when String        then !field.empty?
        when Array(String) then !field.empty?
        else                    false
        end
      end

      private def print_block(
        output : IO,
        entries : Array(Tuple(String, String)),
        formatter : TextFormatter,
        color : Bool,
        bullet : Bool = true,
      ) : Nil
        width = entries.max_of(&.[0].size)
        entries.each_with_index do |(name, value), index|
          prefix = bullet && index.zero? ? "- " : "  "
          text = CuratorContacts.plain_text(value)
          styled_key = color ? "#{TextFormatter::KEY}#{name}#{TextFormatter::RESET}" : name
          styled_value = color ? formatter.style_cell(name, text) : text
          output.puts "  #{prefix}#{formatter.ljust_visible(styled_key, width)}  #{styled_value}"
        end
      end

      private def print_print_spec(output : IO, entry : JSON::Any, color : Bool) : Nil
        parts = Fields.print_spec_parts(entry)
        if parts
          output.puts "  - #{styled_label("name", color)}: #{parts[:label]}"
          quantity = parts[:quantity]
          suffix = quantity ? " #{quantity}" : ""
          output.puts "    #{styled_label("quantity", color)}:#{suffix}"
          print_stl_lines(output, entry, color)
        else
          print_stl_only_spec(output, entry, color) || return
        end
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

      private def print_stl_lines(output : IO, entry : JSON::Any, color : Bool) : Nil
        {"stl_filename", "stl_file_url"}.each do |key|
          value = Fields.text_field(entry, key)
          next unless value

          output.puts "    #{styled_label(key, color)}: #{value}"
        end
      end

      private def print_stl_only_spec(output : IO, entry : JSON::Any, color : Bool) : Bool
        filename = Fields.text_field(entry, "stl_filename")
        url = Fields.text_field(entry, "stl_file_url")
        return false unless filename || url

        output.puts "    #{styled_label("stl_filename", color)}: #{filename}" if filename
        output.puts "    #{styled_label("stl_file_url", color)}: #{url}" if url
        true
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

      private def heading(title : String, color : Bool) : String
        color ? "#{TextFormatter::BOLD}#{title}#{TextFormatter::RESET}" : title
      end
    end
  end
end
