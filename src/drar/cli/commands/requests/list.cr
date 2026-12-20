require "option_parser"

require "../../command"

module Drar
  module CLI
    # Lists the requests one page at a time.
    class RequestsList < Command
      getter resource : String = "requests"
      getter action : String = "list"
      getter summary : String = "List the requests available to the account"

      def setup(parser : OptionParser, flags : Flags) : Nil
        flags.on parser, "--page=N", "Page to read (default 1)"
        flags.on parser, "--per-page=N", "Records per page (default 25)"
      end

      def run(options : Options, output : IO) : Int32
        formatter = options.formatter
        page = options.client.requests(page_number(options), page_size(options))

        records = page.records.map { |json| record(json) }

        formatter.list output, records

        EXIT_SUCCESS
      end

      # One request as a row. Every column is present even when the record
      # leaves it out, so a table keeps one shape and a missing value is a
      # blank cell rather than a shifted column.
      private def record(json : JSON::Any) : Record
        Record{
          "id"            => Fields.text_field(json, "id"),
          "type"          => Fields.text_field(json, "type"),
          "quantity"      => Fields.text_field(json, "quantity"),
          "product"       => product(json),
          "progress"      => progress(json),
          "deadline_date" => Fields.text_field(json, "deadline_date"),
          "region"        => Fields.text_value(json, "location", "region"),
          "country"       => Fields.text_value(json, "country"),
          "created_at"    => Fields.text_field(json, "created_at"),
        }
      end

      # The product name, with the variant on the next line when there is one.
      private def product(json : JSON::Any) : String?
        name = Fields.node(json, "product").try { |value| Fields.product_name(value) }
        lines = [name, variant(json)].compact
        lines.empty? ? nil : lines.join("\n")
      end

      # The variant as `SKU (slug)`, the one of them that is there, or the
      # richer options/name display when neither is.
      private def variant(json : JSON::Any) : String?
        product_variant = Fields.node(json, "product_variant")
        return unless product_variant

        sku = Fields.localized(product_variant, "sku")
        slug = Fields.localized(product_variant, "slug")
        base = sku && slug ? "#{sku} (#{slug})" : (sku || slug)
        return base if base

        Fields.variant(product_variant)
      end

      # How far the request got: reserved / printed / shipped, with a missing
      # count as zero and nothing at all when none of them is there.
      private def progress(json : JSON::Any) : String?
        counts = {"reserved", "printed", "shipped"}.map { |name| Fields.text_field(json, name) }
        return if counts.all?(Nil)

        counts.map { |value| value || "0" }.join(" / ")
      end
    end

    register RequestsList.new
  end
end
