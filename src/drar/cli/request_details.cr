require "./record"
require "./curator_contacts"
require "./formatters/text"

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

      # Adds the resolved quality check flag to a curated record for JSON and
      # markdown, preferring the top-level field over the nested request.
      def add_quality_check_field(record : Record, data : JSON::Any, request : JSON::Any?) : Nil
        value = quality_check_value(data, request)
        return unless value
        field = Fields.field("quality_check_passed", value)
        record["quality_check_passed"] = field if usable?(field)
      end

      # Adds the shipping reports with their tracking entries to a curated
      # record for JSON and markdown.
      def add_fulfillment_reports_field(record : Record, data : JSON::Any) : Nil
        value = data.as_h?.try { |entries| entries["fulfillment_reports"]? }
        return unless value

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
        keys = DESCRIPTION_KEYS + INSTRUCTION_KEYS + %w[quality_check_passed fulfillment_reports stl_files]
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

      # Writes the `fulfillment_reports` section with shipping and tracking
      # details, omitted when there are no reports.
      def print_fulfillment_reports(output : IO, reports : JSON::Any?, color : Bool) : Nil
        blocks = report_blocks(reports)
        return if blocks.empty?

        output.puts heading("fulfillment_reports", color)
        formatter = TextFormatter.new
        blocks.each { |block| print_block(output, block, formatter, color, bullet: false) }
      end

      # Writes the `quality_check` notice when the check was not passed.
      def print_quality_check(output : IO, data : JSON::Any, request : JSON::Any?, color : Bool) : Nil
        value = quality_check_value(data, request)
        return unless quality_check_failed?(value)

        output.puts heading("quality_check", color)
        output.puts "  not passed"
      end

      def quality_check_failed?(value : JSON::Any?) : Bool
        return false unless value

        case value.raw
        when Bool   then !value.as_bool
        when String then value.as_s == "false"
        else             false
        end
      end

      def quality_check_value(data : JSON::Any, request : JSON::Any?) : JSON::Any?
        hash = data.as_h?
        if hash
          value = hash["quality_check_passed"]?
          return value if usable_quality_value?(value)
        end
        value = request.try(&.as_h?).try { |entries| entries["quality_check_passed"]? }
        usable_quality_value?(value) ? value : nil
      end

      private def usable_quality_value?(value : JSON::Any?) : Bool
        return false unless value

        case value.raw
        when Nil    then false
        when String then !value.as_s.empty?
        else             true
        end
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

      private def report_blocks(value : JSON::Any?) : Array(Array(Tuple(String, String)))
        array = value.try(&.as_a?)
        return [] of Array(Tuple(String, String)) unless array

        array.compact_map do |report|
          hash = report.as_h?
          next unless hash

          entries = [] of Tuple(String, String)
          flatten_report(report, "", entries)
          entries.empty? ? nil : entries
        end
      end

      private def flatten_report(node : JSON::Any, prefix : String, entries : Array(Tuple(String, String))) : Nil
        if hash = node.as_h?
          hash.each do |key, value|
            flatten_report_value(value, prefix.empty? ? key : "#{prefix}.#{key}", entries)
          end
        elsif array = node.as_a?
          array.each_with_index do |item, index|
            flatten_report_value(item, prefix.empty? ? (index + 1).to_s : "#{prefix}.#{index + 1}", entries)
          end
        end
      end

      private def flatten_report_value(value : JSON::Any, name : String, entries : Array(Tuple(String, String))) : Nil
        if value.as_h?
          flatten_report(value, name, entries)
        elsif array = value.as_a?
          containers = array.any? { |item| !item.as_h?.nil? || !item.as_a?.nil? }
          if !containers
            scalars = array.compact_map { |item| Fields.scalar(item) }.reject(&.empty?)
            entries << {name, scalars.join(", ")} unless scalars.empty?
          else
            flatten_report(value, name, entries)
          end
        elsif text = Fields.at(name, value) || Fields.scalar(value)
          entries << {name, text} unless text.empty?
        end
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

      private def heading(title : String, color : Bool) : String
        color ? "#{TextFormatter::BOLD}#{title}#{TextFormatter::RESET}" : title
      end
    end
  end
end
