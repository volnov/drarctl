require "./record"
require "./formatters/text"

module Drar
  module CLI
    # Renders nested JSON values as aligned text entries and indented sections.
    module SectionedView
      extend self

      # Writes one titled section, omitted when it has nothing to show.
      def section(
        output : IO,
        title : String,
        value : JSON::Any,
        indent : Int32,
        formatter : TextFormatter,
        color : Bool,
      ) : Nil
        body = lines(value, indent + 2, title, formatter, color)
        return if body.empty?

        output.puts "#{" " * indent}#{heading(title, color)}"
        body.each { |line| output.puts line }
      end

      # The lines of one JSON value: objects as aligned scalar entries and
      # arrays as `- ` entries, with nested values as indented sections.
      def lines(
        value : JSON::Any,
        indent : Int32,
        name : String,
        formatter : TextFormatter,
        color : Bool,
      ) : Array(String)
        if hash = value.as_h?
          hash_lines(hash, indent, formatter, color)
        elsif array = value.as_a?
          array_lines(array, indent, name, formatter, color)
        else
          [] of String
        end
      end

      # The aligned entries of an object, with nested values as subsections.
      def hash_lines(
        hash : Hash(String, JSON::Any),
        indent : Int32,
        formatter : TextFormatter,
        color : Bool,
      ) : Array(String)
        scalars, nested = split(hash)
        entries, width = aligned(scalars)
        lines = entries.map { |(name, text)| entry(indent, "", name, text, width, formatter, color) }

        nested.each do |name, value|
          body = self.lines(value, indent + 2, name, formatter, color)
          next if body.empty?

          lines << "#{" " * indent}#{heading(name, color)}"
          lines.concat body
        end
        lines
      end

      # One `- key  value` entry per array item, continuation lines indented
      # under the dash.
      private def array_lines(
        array : Array(JSON::Any),
        indent : Int32,
        name : String,
        formatter : TextFormatter,
        color : Bool,
      ) : Array(String)
        lines = [] of String
        array.each do |item|
          if hash = item.as_h?
            lines.concat(object_entry_lines(hash, indent, formatter, color))
          elsif nested = item.as_a?
            nested_lines = array_lines(nested, indent + 2, name, formatter, color)
            next if nested_lines.empty?

            lines << "#{" " * indent}-"
            lines.concat nested_lines
          elsif text = Fields.scalar(item)
            lines << "#{" " * indent}- #{styled(name, text, formatter, color)}"
          end
        end
        lines
      end

      # One object of an array: the first scalar shares the `- ` line and
      # every other entry lines up under it.
      private def object_entry_lines(
        hash : Hash(String, JSON::Any),
        indent : Int32,
        formatter : TextFormatter,
        color : Bool,
      ) : Array(String)
        scalars, nested = split(hash)
        entries, width = aligned(scalars)
        lines = [] of String

        entries.each_with_index do |(name, text), index|
          prefix = index.zero? ? "- " : "  "
          lines << entry(indent, prefix, name, text, width, formatter, color)
        end

        nested_sections = [] of Tuple(String, Array(String))
        nested.each do |name, value|
          body = lines(value, indent + 4, name, formatter, color)
          nested_sections << {name, body} unless body.empty?
        end
        return lines if entries.empty? && nested_sections.empty?

        lines << "#{" " * indent}-" if entries.empty?
        nested_sections.each do |name, body|
          lines << "#{" " * (indent + 2)}#{heading(name, color)}"
          lines.concat body
        end
        lines
      end

      # The scalar entries that carry text, aligned by their widest name.
      # An epoch `*_at` reads as the RFC 3339 timestamp the flat fields show.
      private def aligned(scalars : Array(Tuple(String, JSON::Any))) : Tuple(Array(Tuple(String, String)), Int32)
        entries = scalars.compact_map do |(name, value)|
          text = Fields.at(name, value) || Fields.scalar(value)
          next if text.nil? || text.empty?

          {name, text}
        end
        {entries, entries.max_of?(&.[0].size) || 0}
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

      private def complex?(value : JSON::Any) : Bool
        !value.as_h?.nil? || !value.as_a?.nil?
      end

      private def entry(
        indent : Int32,
        prefix : String,
        name : String,
        text : String,
        width : Int32,
        formatter : TextFormatter,
        color : Bool,
      ) : String
        key = formatter.ljust_visible(styled_key(name, formatter, color), width)
        "#{" " * indent}#{prefix}#{key}  #{styled(name, text, formatter, color)}"
      end

      private def heading(title : String, color : Bool) : String
        color ? "#{TextFormatter::BOLD}#{title}#{TextFormatter::RESET}" : title
      end

      private def styled_key(name : String, formatter : TextFormatter, color : Bool) : String
        color ? "#{TextFormatter::KEY}#{name}#{TextFormatter::RESET}" : name
      end

      private def styled(name : String, text : String, formatter : TextFormatter, color : Bool) : String
        color ? formatter.style_cell(name, text) : text
      end
    end
  end
end
