require "./record"

module Drar
  module CLI
    # Writes records to an IO, one subclass per `--format` name.
    abstract class Formatter
      # The formats `--format` accepts, each under the name that picks it.
      FORMATS = {
        "text"     => TextFormatter,
        "json"     => JSONFormatter,
        "markdown" => MarkdownFormatter,
      } of String => Formatter.class

      # The format a run that names none is given.
      DEFAULT = "text"

      # The formatter *name* spells, or `nil` when no format answers to it.
      def self.for?(name : String) : Formatter?
        FORMATS[name]?.try(&.new)
      end

      # The names `--format` accepts, as `drarctl --help` lists them.
      def self.names : Array(String)
        FORMATS.keys
      end

      # Writes every one of *records* to *io*.
      abstract def list(io : IO, records : Array(Record)) : Nil

      # Writes one record to *io*. A format that tells a single record from a
      # list of one overrides this; the rest write the list.
      def single(io : IO, record : Record) : Nil
        list io, [record]
      end

      # What *value* reads as in a cell: a list joined by commas, and nothing
      # at all for a field that holds nothing.
      def cell(value : Field) : String
        case value
        in String        then value
        in Array(String) then value.join(", ")
        in Nil           then ""
        end
      end

      # The field names of *records*, each in the place it was first given.
      def columns(records : Array(Record)) : Array(String)
        records.flat_map(&.keys).uniq!
      end

      # The cells of every one of *records*, under *columns*.
      def rows(columns : Array(String), records : Array(Record)) : Array(Array(String))
        records.map { |record| columns.map { |name| cell(record[name]?) } }
      end

      # How wide each column of *rows* has to be for the cells to line up.
      def widths(rows : Array(Array(String))) : Array(Int32)
        return [] of Int32 if rows.empty?

        Array.new(rows.first.size) { |index| rows.max_of { |row| visible_size(row[index]) } }
      end

      # The number of visible characters in *value*, with ANSI SGR escape
      # sequences (such as color and style codes) not counted.
      def visible_size(value : String) : Int32
        value.gsub(/\e\[[0-9;]*[mK]/, "").size
      end

      # Left-justifies *value* to *width* visible characters, padding with
      # spaces. ANSI escape sequences in *value* are not counted.
      def ljust_visible(value : String, width : Int32) : String
        padding = width - visible_size(value)
        padding = 0 if padding < 0
        value + (" " * padding)
      end
    end
  end
end
