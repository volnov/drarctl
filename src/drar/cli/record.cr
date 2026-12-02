module Drar
  module CLI
    # What one field of a record holds: a string, a list of them, or nothing
    # at all for a field the API left out.
    alias Field = (String | Array(String))?

    # One record on its way out, under the field names the API uses.
    #
    # A `Hash` keeps what it was given in the order it was given, so the
    # literal is also the order every format prints the fields in.
    alias Record = Hash(String, Field)

    # Turns the API's JSON into `Record`s the formatters write.
    module Fields
      extend self

      # The top-level fields of *json*, with nested values written as compact
      # JSON so a table cell stays one line.
      def record(json : JSON::Any) : Record
        record = Record.new
        json.as_h?.try &.each do |name, value|
          record[name] = field(name, value)
        end
        record
      end

      # The object an endpoint wrapped in `data`, or *json* itself.
      def unwrap(json : JSON::Any) : JSON::Any
        return json unless json.as_h?

        data = json["data"]?
        return json unless data

        data.as_h? ? data : json
      end

      # The value at *path*, e.g. `value(json, "product", "name_uk")`.
      def value(json : JSON::Any, *path : String) : String?
        current = json
        path.each do |key|
          hash = current.as_h?
          return unless hash

          current = hash[key]?
          return unless current
        end
        at(path.last, current) || scalar(current)
      end

      # One field as a formatter reads it.
      def field(value : JSON::Any) : Field
        field(nil, value)
      end

      # One named field: a `*_at` the API sent as epoch seconds is shown the
      # way every other timestamp is, in RFC 3339.
      def field(name : String?, value : JSON::Any) : Field
        at(name, value) || case value.raw
        when Nil
          nil
        when String
          value.as_s
        when Bool
          value.as_bool.to_s
        when Int64
          value.as_i64.to_s
        when Float64
          value.as_f.to_s
        when Array(JSON::Any)
          value.as_a.compact_map do |entry|
            next if entry.raw.nil?

            scalar(entry) || entry.to_json
          end
        else
          value.to_json
        end
      end

      # A `*_at` field the API sent as epoch seconds, in RFC 3339.
      def at(name : String?, value : JSON::Any) : String?
        return unless name && name.ends_with?("_at")

        seconds = value.raw.as?(Int64)
        return unless seconds && 0 <= seconds < 253_402_300_800

        Time.unix(seconds).to_utc.to_rfc3339
      end

      # A nested value flattened into one cell.
      def scalar(value : JSON::Any) : String?
        case value.raw
        when Nil     then nil
        when Bool    then value.as_bool.to_s
        when Int64   then value.as_i64.to_s
        when Float64 then value.as_f.to_s
        else              value.as_s? || value.to_json
        end
      end
    end
  end
end
