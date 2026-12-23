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

      # Writes a list summary before the records. Formats that carry no such
      # line leave it empty.
      def summary(io : IO, shown : Int32, total : Int32, resource : String) : Nil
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

      # How wide each column of *rows* has to be for the cells to line up,
      # counting a multi-line cell by its widest line.
      def widths(rows : Array(Array(String))) : Array(Int32)
        return [] of Int32 if rows.empty?

        Array.new(rows.first.size) { |index| rows.max_of { |row| cell_width(row[index]) } }
      end

      # The widest visible line of a cell that may span lines.
      def cell_width(value : String) : Int32
        lines = value.split('\n')
        return 0 if lines.empty?

        lines.max_of { |line| visible_size(line) }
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

      # Right-justifies *value* to *width* visible characters, padding with
      # spaces on the left. ANSI escape sequences in *value* are not counted.
      def rjust_visible(value : String, width : Int32) : String
        padding = width - visible_size(value)
        padding = 0 if padding < 0
        (" " * padding) + value
      end

      # Pads *value* to *width*, on the left for a numeric column and on the
      # right for every other one.
      def align_visible(value : String, width : Int32, numeric : Bool) : String
        numeric ? rjust_visible(value, width) : ljust_visible(value, width)
      end

      # The field-name tokens that make a column a count or an amount.
      NUMERIC_TOKENS = %w[
        quantity quantities reserved printed shipped count total amount price
        cost weight
      ]

      # The final field-name tokens that make a field an identifier
      # (`id`, `product_id`, `request`, `ttn`, `filament_type_ids`).
      IDENTIFIER_TOKENS = %w[id ids request number ttn sku slug branch branches]

      # Resource names that end a field name when it references that resource
      # (`printer`, `printer_model`, `manufacturer`, `product`).
      REFERENCE_TOKENS = %w[printer manufacturer model product]

      # Whether *name* is an identifier or a reference to another resource.
      def identifier?(name : String) : Bool
        tokens = field_tokens(name)
        return false if tokens.empty?

        token = tokens.last
        IDENTIFIER_TOKENS.includes?(token) || REFERENCE_TOKENS.includes?(token)
      end

      # Whether *name* is a numeric field, so its column is right-aligned: a
      # quantity or an amount, and not an identifier.
      def numeric?(name : String) : Bool
        tokens = field_tokens(name)
        return false if tokens.any? { |token| IDENTIFIER_TOKENS.includes?(token) }
        return false if identifier?(name)

        tokens.any? { |token| NUMERIC_TOKENS.includes?(token) }
      end

      private def field_tokens(name : String) : Array(String)
        name.downcase.split(/[^a-z0-9]+/).reject(&.empty?)
      end
    end
  end
end
