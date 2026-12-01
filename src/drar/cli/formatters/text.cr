require "../formatter"

module Drar
  module CLI
    # Aligned columns, one record per line and no header: what a person reads
    # and what `cut` and `awk` work on.
    class TextFormatter < Formatter
      GAP = "  "

      # What a list with nothing in it says.
      EMPTY = "No records."

      def list(io : IO, records : Array(Record)) : Nil
        if records.empty?
          io.puts EMPTY
          return
        end

        grid = rows(columns(records), records)
        width = widths(grid)

        grid.each do |row|
          line = row.map_with_index { |value, index| value.ljust(width[index]) }.join(GAP)
          io.puts line.rstrip
        end
      end

      # One record as a key/value table, the shape `drarctl <resource> get`
      # uses.
      def single(io : IO, record : Record) : Nil
        return if record.empty?

        width = record.keys.max_of(&.size)
        record.each do |name, value|
          io.puts "#{name.ljust(width)}  #{cell(value)}"
        end
      end
    end
  end
end
