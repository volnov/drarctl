require "../formatter"

module Drar
  module CLI
    # A table with a header row of the API's own field names.
    class MarkdownFormatter < Formatter
      RULE = "---"

      def list(io : IO, records : Array(Record)) : Nil
        names = columns(records)
        return if names.empty?

        body = rows(names, records)
        width = widths([names] + body).map { |size| Math.max(size, RULE.size) }

        io.puts row(names, width)
        io.puts row(width.map { |size| RULE.ljust(size, '-') }, width)
        body.each { |cells| io.puts row(cells, width) }
      end

      # What *value* reads as in a cell, with every `|` escaped.
      def cell(value : Field) : String
        super.gsub('|', "\\|")
      end

      # One table line: *cells* padded to *width* between pipes.
      def row(cells : Array(String), width : Array(Int32)) : String
        padded = cells.map_with_index { |value, index| value.ljust(width[index]) }

        "| #{padded.join(" | ")} |"
      end
    end
  end
end
