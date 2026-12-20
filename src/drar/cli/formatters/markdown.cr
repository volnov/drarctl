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
        numeric = names.map { |name| numeric?(name) }

        io.puts row(names, width, numeric)
        io.puts rule(width, numeric)
        body.each { |cells| io.puts row(cells, width, numeric) }
      end

      # What *value* reads as in a cell, with every `|` escaped and a line
      # break written as `<br>` so the row stays one table line.
      def cell(value : Field) : String
        super.gsub('|', "\\|").gsub('\n', "<br>")
      end

      # One table line: *cells* padded to *width* between pipes, on the left
      # for a numeric column and on the right for every other one.
      def row(
        cells : Array(String),
        width : Array(Int32),
        numeric : Array(Bool) = Array(Bool).new(width.size, false),
      ) : String
        padded = cells.map_with_index do |value, index|
          align_visible(value, width[index], numeric[index]? || false)
        end

        "| #{padded.join(" | ")} |"
      end

      # The header rule: a run of dashes, ended by `:` for a column whose
      # cells are right-aligned.
      def rule(width : Array(Int32), numeric : Array(Bool)) : String
        cells = width.map_with_index do |size, index|
          numeric[index]? ? "#{"-" * (size - 1)}:" : "-" * size
        end

        "| #{cells.join(" | ")} |"
      end
    end
  end
end
