require "../../record"
require "../../formatters/text"
require "../../sectioned_view"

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
          sections.each do |name, value|
            SectionedView.section @output, name, value, 0, @formatter, @color
          end
        end

        private def complex?(value : JSON::Any) : Bool
          !value.as_h?.nil? || !value.as_a?.nil?
        end
      end
    end
  end
end
