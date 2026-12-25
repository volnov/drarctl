require "./record"
require "./formatters/text"

module Drar
  module CLI
    # Reads the curator contacts a request payload provides and prints them as
    # one curated section. Only fields present in the payload are shown.
    module CuratorContacts
      extend self

      # Known curator fields in the order a pressman reads them; any other
      # field the API sends follows in its own order.
      FIELDS = %w[
        name nickname code id contact telegram email phone whatsapp
        whatsapp_pressmen contacts_for_pressman signal signal_pressman
        curator_contacts region country avatar_url avatar
      ]

      # The record keys that belong to the curator section and leave the flat
      # text table.
      SOURCE_KEYS = %w[
        curators_contact_info curator curator_id contact
        contacts_for_pressman contacts_for_pressman_html curator_contacts
      ]

      # HTML-rich text as plain lines, with blank blocks left out.
      def plain_text(text : String) : String
        text
          .gsub(/<br\s*\/?>/i, "\n")
          .gsub(/<\/(p|div|li|h[1-6])>/i, "\n")
          .gsub(/<[^>]*>/, "")
          .gsub(/&nbsp;/i, " ")
          .gsub(/&lt;/i, "<")
          .gsub(/&gt;/i, ">")
          .gsub(/&quot;/i, "\"")
          .gsub(/&#39;|&#x27;|&apos;/i, "'")
          .gsub(/&amp;/i, "&")
          .split('\n')
          .map(&.gsub(/[ \t]+/, " ").strip)
          .reject(&.empty?)
          .join("\n")
      end

      alias Section = NamedTuple(blocks: Array(Array(Tuple(String, String))), listed: Bool)

      # Writes the `curator` section of *request*, or nothing when no usable
      # curator data is present.
      def print_section(output : IO, request : JSON::Any?, color : Bool) : Nil
        result = section(request)
        blocks = result[:blocks]
        return if blocks.empty?

        output.puts heading("curator", color)
        formatter = TextFormatter.new
        listed = result[:listed]
        blocks.each { |entries| print_entries(output, entries, formatter, color, listed) }
      end

      # Removes the curator source fields from the flat text record so they
      # only read through the curated section and never as raw JSON.
      def drop_fields(record : Record, request : JSON::Any?) : Nil
        SOURCE_KEYS.each { |key| record.delete(key) }

        if request
          user = request.as_h?.try { |hash| hash["user"]? }
          record.delete("user") unless user && scalar(user)
        end
      end

      # Keeps the product fallback contacts on the record for JSON and
      # markdown, sanitized so no HTML is left in the output.
      def add_fallback_fields(record : Record, request : JSON::Any?) : Nil
        hash = request.try(&.as_h?)
        product = hash.try { |entries| entries["product"]? }
        phash = product.try(&.as_h?)
        return unless phash

        if raw = scalar(phash["contacts_for_pressman"]?) || scalar(phash["contacts_for_pressman_html"]?)
          text = plain_text(raw)
          record["contacts_for_pressman"] = text unless text.empty?
        end
        if value = phash["curator_contacts"]?
          field = Fields.field("curator_contacts", value)
          record["curator_contacts"] = field if usable?(field)
        end
      end

      private def usable?(field : Field) : Bool
        case field
        when String        then !field.empty?
        when Array(String) then !field.empty?
        else                    false
        end
      end

      # The contact blocks in source order: `curators_contact_info`, then a
      # `curator` object or array, its id, the request user, the request
      # contact, and finally the product pressman contacts.
      private def section(request : JSON::Any?) : Section
        hash = request.try(&.as_h?)
        return {blocks: [] of Array(Tuple(String, String)), listed: false} unless hash

        if value = hash["curators_contact_info"]?
          blocks = blocks_from(value)
          return {blocks: blocks, listed: !value.as_a?.nil?} unless blocks.empty?
        end
        if value = hash["curator"]?
          blocks = blocks_from(value)
          return {blocks: blocks, listed: !value.as_a?.nil?} unless blocks.empty?
        end

        if id = scalar(hash["curator_id"]?)
          block = [] of Tuple(String, String)
          block << {"id", id}
          return {blocks: [block], listed: false}
        end

        blocks = blocks_from(hash["user"]?)
        return {blocks: blocks, listed: false} unless blocks.empty?

        if contact = scalar(hash["contact"]?)
          block = [] of Tuple(String, String)
          block << {"contact", contact}
          return {blocks: [block], listed: false}
        end

        {blocks: product_blocks(hash["product"]?), listed: false}
      end

      private def blocks_from(value : JSON::Any?) : Array(Array(Tuple(String, String)))
        objects(value).compact_map do |node|
          entries = [] of Tuple(String, String)
          flatten(node, "", entries)
          ordered = order(entries)
          ordered.empty? ? nil : ordered
        end
      end

      private def product_blocks(value : JSON::Any?) : Array(Array(Tuple(String, String)))
        hash = value.try(&.as_h?)
        return [] of Array(Tuple(String, String)) unless hash

        entries = [] of Tuple(String, String)
        if raw = scalar(hash["contacts_for_pressman"]?) || scalar(hash["contacts_for_pressman_html"]?)
          text = plain_text(raw)
          entries << {"contacts_for_pressman", text} unless text.empty?
        end
        if contacts = list_text(hash["curator_contacts"]?)
          entries << {"curator_contacts", contacts}
        end

        ordered = order(entries)
        ordered.empty? ? [] of Array(Tuple(String, String)) : [ordered]
      end

      private def objects(value : JSON::Any?) : Array(JSON::Any)
        return [] of JSON::Any unless value
        return [value] if value.as_h?

        value.as_a?.try { |items| items.compact_map { |item| item.as_h? ? item : nil } } || [] of JSON::Any
      end

      # A scalar as text, or nil for null, a blank string or a container.
      private def scalar(value : JSON::Any?) : String?
        return unless value

        case value.raw
        when Nil     then nil
        when String  then value.as_s.presence
        when Bool    then value.as_bool.to_s
        when Int64   then value.as_i64.to_s
        when Float64 then value.as_f.to_s
        end
      end

      # A scalar or array of scalars as one comma-joined string.
      private def list_text(value : JSON::Any?) : String?
        return unless value
        if array = value.as_a?
          items = array.compact_map { |item| scalar(item) }
          items.empty? ? nil : items.join(", ")
        else
          scalar(value)
        end
      end

      # Every scalar under *node*, nested objects with dot-joined names and a
      # scalar array joined by commas, so the section never shows raw JSON.
      private def flatten(node : JSON::Any, prefix : String, entries : Array(Tuple(String, String))) : Nil
        if hash = node.as_h?
          hash.each do |key, value|
            flatten_value(value, prefix.empty? ? key : "#{prefix}.#{key}", entries)
          end
        end
      end

      private def flatten_value(value : JSON::Any, name : String, entries : Array(Tuple(String, String))) : Nil
        if value.as_h?
          flatten(value, name, entries)
        elsif array = value.as_a?
          containers = array.any? { |item| !item.as_h?.nil? || !item.as_a?.nil? }
          if !containers
            scalars = array.compact_map { |item| scalar(item) }
            entries << {name, scalars.join(", ")} unless scalars.empty?
          else
            array.each_with_index do |item, index|
              flatten_value(item, "#{name}.#{index + 1}", entries)
            end
          end
        elsif text = scalar(value)
          entries << {name, text}
        end
      end

      private def order(entries : Array(Tuple(String, String))) : Array(Tuple(String, String))
        indexed = entries.map_with_index { |entry, index| {entry, index} }
        indexed.sort_by { |(entry, index)| {FIELDS.index(entry[0]) || FIELDS.size, index} }
          .map { |(entry, _)| entry }
      end

      private def print_entries(
        output : IO,
        entries : Array(Tuple(String, String)),
        formatter : TextFormatter,
        color : Bool,
        block : Bool,
      ) : Nil
        width = entries.max_of(&.[0].size)
        entries.each_with_index do |(name, value), index|
          prefix = block ? (index.zero? ? "- " : "  ") : ""
          text = plain_text(value)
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
