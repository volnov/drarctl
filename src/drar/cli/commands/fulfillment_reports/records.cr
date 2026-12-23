require "../../record"
require "../../formatters/text"

module Drar
  module CLI
    # The detail view the fulfillment-report commands print.
    module FulfillmentReportRecords
      extend self

      # Writes one fulfillment report: every field for JSON and markdown, and
      # a sectioned view for text.
      def single(formatter : Formatter, output : IO, json : JSON::Any) : Nil
        data = Fields.unwrap(json)
        record = Fields.record(data)

        if formatter.is_a?(TextFormatter)
          TextView.new(formatter, output).print(record, data)
        else
          formatter.single output, record
        end
      end

      # The text view: the scalar fields as an aligned table, then one section
      # per nested object or array.
      private class TextView
        def initialize(@formatter : TextFormatter, @output : IO)
          @color = @formatter.color?(@output)
        end

        def print(record : Record, data : JSON::Any) : Nil
          scalars = Record.new
          sections = [] of Tuple(String, JSON::Any)
          hash = data.as_h?

          record.each do |name, value|
            nested = hash.try { |entries| entries[name]? }
            if nested && complex?(nested)
              sections << {name, nested}
            else
              scalars[name] = value
            end
          end

          @formatter.single @output, scalars
          sections.each { |name, value| section(name, value, 0) }
        end

        private def complex?(value : JSON::Any) : Bool
          !value.as_h?.nil? || !value.as_a?.nil?
        end

        # One titled block, omitted when it has nothing to show.
        private def section(title : String, value : JSON::Any, indent : Int32) : Nil
          body = lines(value, indent + 2, title)
          return if body.empty?

          @output.puts "#{" " * indent}#{heading(title)}"
          body.each { |line| @output.puts line }
        end

        private def lines(value : JSON::Any, indent : Int32, name : String) : Array(String)
          if hash = value.as_h?
            hash_lines(hash, indent)
          elsif array = value.as_a?
            array_lines(array, indent, name)
          else
            [] of String
          end
        end

        # The aligned entries of an object, with nested values as subsections.
        private def hash_lines(hash : Hash(String, JSON::Any), indent : Int32) : Array(String)
          scalars, nested = split(hash)
          entries, width = aligned(scalars)
          lines = entries.map { |name, text| entry(indent, "", name, text, width) }

          nested.each { |name, value| subsection(lines, name, value, indent) }
          lines
        end

        # One `- key  value` entry per array item, continuation lines indented
        # under the dash.
        private def array_lines(array : Array(JSON::Any), indent : Int32, name : String) : Array(String)
          lines = [] of String
          array.each do |item|
            if hash = item.as_h?
              lines.concat(object_entry_lines(hash, indent))
            elsif nested = item.as_a?
              lines << "#{" " * indent}-"
              lines.concat(array_lines(nested, indent + 2, name))
            elsif text = Fields.scalar(item)
              lines << "#{" " * indent}- #{styled(name, text)}"
            end
          end
          lines
        end

        # One object of an array: the first scalar shares the `- ` line and
        # every other entry lines up under it.
        private def object_entry_lines(hash : Hash(String, JSON::Any), indent : Int32) : Array(String)
          scalars, nested = split(hash)
          entries, width = aligned(scalars)
          lines = [] of String

          entries.each_with_index do |(name, text), index|
            prefix = index.zero? ? "- " : "  "
            lines << entry(indent, prefix, name, text, width)
          end

          lines << "#{" " * indent}-" if entries.empty?
          nested.each { |name, value| subsection(lines, name, value, indent + 2) }
          lines
        end

        # The scalar entries that carry text, aligned by their widest name.
        # An epoch `*_at` reads as the RFC 3339 timestamp the flat fields show.
        private def aligned(scalars : Array(Tuple(String, JSON::Any))) : Tuple(Array(Tuple(String, String)), Int32)
          entries = scalars.compact_map do |(name, value)|
            text = Fields.at(name, value) || Fields.scalar(value)
            text ? {name, text} : nil
          end
          {entries, entries.max_of?(&.[0].size) || 0}
        end

        private def subsection(entries : Array(String), name : String, value : JSON::Any, indent : Int32) : Nil
          body = lines(value, indent + 2, name)
          return if body.empty?

          entries << "#{" " * indent}#{heading(name)}"
          entries.concat body
        end

        private def split(hash : Hash(String, JSON::Any)) : Tuple(Array(Tuple(String, JSON::Any)), Array(Tuple(String, JSON::Any)))
          scalars = [] of Tuple(String, JSON::Any)
          nested = [] of Tuple(String, JSON::Any)
          hash.each do |name, value|
            if complex?(value)
              nested << {name, value}
            else
              scalars << {name, value}
            end
          end
          {scalars, nested}
        end

        private def entry(indent : Int32, prefix : String, name : String, text : String, width : Int32) : String
          key = @formatter.ljust_visible(styled_key(name), width)
          "#{" " * indent}#{prefix}#{key}  #{styled(name, text)}"
        end

        private def heading(title : String) : String
          @color ? "#{TextFormatter::BOLD}#{title}#{TextFormatter::RESET}" : title
        end

        private def styled_key(name : String) : String
          @color ? "#{TextFormatter::KEY}#{name}#{TextFormatter::RESET}" : name
        end

        private def styled(name : String, text : String) : String
          @color ? @formatter.style_cell(name, text) : text
        end
      end
    end
  end
end
