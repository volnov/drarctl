require "option_parser"

require "../../list_command"

module Drar
  module CLI
    # Lists the requests one page at a time.
    class RequestsList < ListCommand
      getter resource : String = "requests"
      getter action : String = "list"
      getter summary : String = "List the requests available to the account"

      # The region names the web app knows. The API matches them against the
      # request's stored region exactly.
      REGIONS = [
        "Автономна Республіка Крим",
        "Вінницька область",
        "Волинська область",
        "Дніпропетровська область",
        "Донецька область",
        "Житомирська область",
        "Закарпатська область",
        "Запорізька область",
        "Івано-Франківська область",
        "Київська область",
        "Кіровоградська область",
        "Луганська область",
        "Львівська область",
        "Миколаївська область",
        "Одеська область",
        "Полтавська область",
        "Рівненська область",
        "Сумська область",
        "Тернопільська область",
        "Харківська область",
        "Херсонська область",
        "Хмельницька область",
        "Черкаська область",
        "Чернівецька область",
        "Чернігівська область",
      ]

      def examples : Array(String)
        [
          "drarctl requests list",
          "drarctl requests list --type=soldering --limit=10",
          "drarctl requests list --query=\"enclosure\" --sort=created_at",
          "drarctl requests list --region=\"Дніпропетровська\" --special",
        ]
      end

      # `GET /api/requests` clamps per_page to 50.
      def max_limit : Int32?
        50
      end

      # The pool the listed requests live in.
      def web_path(options : Options) : String
        choice(options, "type", REQUEST_TYPES) == "soldering" ? "/soldering-tasks" : "/print-tasks"
      end

      def validate(options : Options) : Nil
        page_size(options)
        filters(options)
      end

      def setup(parser : OptionParser, flags : Flags) : Nil
        setup_limit parser, flags
        setup_output parser, flags
        setup_search parser, flags

        flags.on parser, "--type=TYPE", "Request type: #{REQUEST_TYPES.join(" or ")} (default print)"
        flags.on parser, "--request-scope=SCOPE", "Request scope: #{REQUEST_SCOPES.join(", ")} (default engineering)"
        flags.on parser, "--difficulty=LIST", "Difficulty values, comma separated"
        flags.on parser, "--category=LIST", "Category ids, comma separated"
        flags.on parser, "--filament-type=LIST", "Filament type ids, comma separated"
        flags.on parser, "--printer-type=LIST", "Printer types, comma separated"
        flags.on parser, "--nozzle-diameter=LIST", "Nozzle diameters, comma separated"
        flags.on parser, "--product-color=LIST", "Product colors, comma separated"
        flags.on parser, "--region=LIST", "Regions, comma separated"
        flags.on parser, "--owned-request=ID", "Other requests of the same customer as this request id"
        flags.on parser, "--special [=BOOL]", "Only plastic-donation requests (true when passed alone)"
        flags.on parser, "--special-for-user [=BOOL]", "Requests pinned for the user or needing their printer"
        flags.on parser, "--quality-control [=BOOL]", "Quality-control requests for experts"
        flags.on parser, "--quality-check-passed [=BOOL]", "Products the user has (not) passed the quality check for"
        flags.on parser, "--post-processing-enabled [=BOOL]", "Products with post processing enabled"
        flags.on parser, "--min-product-size=MM", "Minimum product size in millimetres"
        flags.on parser, "--max-product-size=MM", "Maximum product size in millimetres"
      end

      def records_for(options : Options) : Array(Record)
        filters = filters(options)
        records = fetch_pages(options) { |page, per_page| options.client.requests(page, per_page, filters) }

        records.map { |json| record(json) }
      end

      # The API parameters the flags name, in a stable order.
      private def filters(options : Options) : Hash(String, String)
        filters = Hash(String, String).new

        add_search filters, options
        add filters, "type", choice(options, "type", REQUEST_TYPES)
        add filters, "scope", choice(options, "request-scope", REQUEST_SCOPES)
        add filters, "difficulty", text(options, "difficulty")
        add filters, "category", text(options, "category")
        add filters, "filament_type", text(options, "filament-type")
        add filters, "printer_type", text(options, "printer-type")
        add filters, "nozzle_diameter", text(options, "nozzle-diameter")
        add filters, "color", text(options, "product-color")
        add filters, "region", region(options)
        add filters, "owned_request", optional_positive(options, "owned-request").try(&.to_s)
        add filters, "special", boolean(options, "special")
        add filters, "special_for_user", boolean(options, "special-for-user")
        add filters, "quality_control", boolean(options, "quality-control")
        add filters, "quality_check_passed", boolean(options, "quality-check-passed")
        add filters, "post_processing_enabled", boolean(options, "post-processing-enabled")
        add filters, "min_product_size", optional_positive(options, "min-product-size").try(&.to_s)
        add filters, "max_product_size", optional_positive(options, "max-product-size").try(&.to_s)

        filters
      end

      # The comma-separated regions, checked against the web app's names and
      # returned in their canonical spelling.
      private def region(options : Options) : String?
        value = text(options, "region")
        return unless value

        names = value.split(',').map(&.strip)
        raise UsageError.new("--region has an empty region name") if names.any?(&.empty?)

        names.map do |name|
          region = REGIONS.find { |known| region_key(known) == region_key(name) }
          raise UsageError.new("--region has an unknown region: #{name}") unless region

          region
        end.join(',')
      end

      # A region matches by its full or short name, ignoring case.
      private def region_key(name : String) : String
        name.downcase.rchop(" область")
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
