require "../formatter"

module Drar
  module CLI
    # Aligned columns, one record per line and no header: what a person reads
    # and what `cut` and `awk` work on.
    class TextFormatter < Formatter
      GAP = "  "

      # What a list with nothing in it says.
      EMPTY = "No records."

      # ANSI SGR codes used for the gh-like styling.
      RESET  = "\e[0m"
      BOLD   = "\e[1m"
      DIM    = "\e[2m"
      UNDER  = "\e[4m"
      BLUE   = "\e[1;34m"
      KEY    = BLUE
      ACCENT = "\e[1;36m"
      STRING = ""
      TIME   = DIM
      BOOL   = "\e[33m"
      GREEN  = "\e[32m"
      YELLOW = "\e[33m"
      RED    = "\e[31m"

      property color_mode : String = "auto"
      property env : Hash(String, String) = ENV.to_h

      def initialize(color : (Bool | String) = false, env : Hash(String, String)? = nil)
        @color_mode = case color
                      when Bool then color ? "always" : "auto"
                      else           color.to_s
                      end
        @env = env || ENV.to_h
      end

      # Whether *io* should carry color, given the mode and the environment.
      def color?(io : IO) : Bool
        case @color_mode
        when "always" then true
        when "never"  then false
        else
          no_color = @env["NO_COLOR"]?
          return false if no_color && !no_color.empty?
          force = @env["CLICOLOR_FORCE"]?
          return true if force && !force.empty? && force != "0"
          return false if @env["CLICOLOR"]? == "0"
          io.is_a?(IO::FileDescriptor) && io.tty?
        end
      end

      # Writes the gh-style summary line, dimmed when color is on.
      def summary(io : IO, shown : Int32, total : Int32, resource : String) : Nil
        line = "Showing #{shown} of #{total} #{resource}"

        io.puts color?(io) ? "#{DIM}#{line}#{RESET}" : line
      end

      def list(io : IO, records : Array(Record)) : Nil
        if records.empty?
          io.puts EMPTY
          return
        end

        column_names = columns(records)
        grid = rows(column_names, records)
        header = column_names.map(&.upcase)
        numeric = column_names.map { |name| numeric?(name) }
        width = widths([header] + grid)

        color = color?(io)

        # Header row.
        styled_header = header.map_with_index do |value, index|
          styled = color ? "#{BOLD}#{UNDER}#{value}#{RESET}" : value
          align_visible(styled, width[index], numeric[index])
        end
        io.puts styled_header.join(GAP).rstrip

        # A rule under the header, kept plain so it reads the same with or
        # without color.
        io.puts width.map { |size| "-" * size }.join(GAP).rstrip

        grid.each do |row|
          cells = row.map_with_index do |value, index|
            lines(value).map do |line|
              color ? style_cell(column_names[index], line) : line
            end
          end
          print_row io, cells, width, numeric
        end
      end

      # The lines of *value*, always at least one, so a plain cell is a row of
      # one line.
      private def lines(value : String) : Array(String)
        value.empty? ? [""] : value.split('\n')
      end

      # Writes one record, which spans several lines when a cell does: every
      # line is padded to the column widths, with the columns that have no
      # line left blank.
      private def print_row(
        io : IO,
        cells : Array(Array(String)),
        width : Array(Int32),
        numeric : Array(Bool),
      ) : Nil
        height = cells.max_of(&.size)
        height.times do |index|
          line = cells.map_with_index do |cell, column|
            align_visible(cell[index]? || "", width[column], numeric[column])
          end
          io.puts line.join(GAP).rstrip
        end
      end

      # One record as a key/value table, the shape `drarctl <resource> get`
      # uses.
      def single(io : IO, record : Record) : Nil
        return if record.empty?

        width = record.keys.max_of(&.size)
        color = color?(io)

        record.each do |name, value|
          key = color ? wrap(KEY, name) : name
          val = color ? style_cell(name, cell(value)) : cell(value)
          io.puts "#{ljust_visible(key, width)}  #{val}"
        end
      end

      # Styles *value* for a field named *name*: identifiers accent,
      # timestamps dim, booleans yellow and strings plain.
      def style_cell(name : String, value : String) : String
        return value if value.empty?

        if name.downcase == "status"
          case value.downcase
          when "working"  then return wrap(GREEN, value)
          when "updating" then return wrap(YELLOW, value)
          when "broken"   then return wrap(RED, value)
          end
        end

        case value_kind(name, value)
        when :id   then wrap(ACCENT, value)
        when :time then wrap(TIME, value)
        when :bool then wrap(BOOL, value)
        else            wrap(STRING, value)
        end
      end

      private def value_kind(name : String, value : String) : Symbol
        return :id if identifier?(name)
        return :time if timestamp?(name) || timestamp_value?(value)
        return :bool if value == "true" || value == "false"

        :string
      end

      private def wrap(code : String, value : String) : String
        code.empty? ? value : "#{code}#{value}#{RESET}"
      end

      private def identifier?(name : String) : Bool
        tokens = name_tokens(name)
        tokens.includes?("id") || tokens.includes?("branch") ||
          tokens.includes?("branches") || tokens.includes?("number")
      end

      private def timestamp?(name : String) : Bool
        lower = name.downcase
        lower.ends_with?("_at") || lower == "date" || lower == "time" ||
          lower.ends_with?("_date") || lower.ends_with?("_time") ||
          lower == "updated" || lower == "created" ||
          lower.ends_with?("_updated") || lower.ends_with?("_created")
      end

      private def name_tokens(name : String) : Array(String)
        name.downcase.split(/[^a-z0-9]+/).reject(&.empty?)
      end

      private def timestamp_value?(value : String) : Bool
        !!(value =~ /^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}/)
      end
    end
  end
end
