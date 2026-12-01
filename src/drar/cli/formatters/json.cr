require "json"

require "../formatter"

module Drar
  module CLI
    # The API's own field names, indented: an array for a list, an object for a
    # single record.
    class JSONFormatter < Formatter
      INDENT = "  "

      def list(io : IO, records : Array(Record)) : Nil
        JSON.build(io, INDENT) do |json|
          json.array do
            records.each { |record| object json, record }
          end
        end

        io.puts
      end

      def single(io : IO, record : Record) : Nil
        JSON.build(io, INDENT) { |json| object json, record }
        io.puts
      end

      # Writes *record* as one JSON object on *json*.
      def object(json : JSON::Builder, record : Record) : Nil
        json.object do
          record.each { |name, value| json.field name, value }
        end
      end
    end
  end
end
