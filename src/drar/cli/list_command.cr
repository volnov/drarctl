require "big"
require "option_parser"
require "time"

require "./command"
require "../dictionary"

module Drar
  module CLI
    # A command that reads records from a list endpoint.
    #
    # It owns the flags every list shares (`--limit` and `--web`), the optional
    # `--page` flag for lists that choose a starting page, and the readers that
    # turn flags into API parameters. A subclass declares its own flags in
    # `#setup`, names its web page, and builds its filters from them.
    abstract class ListCommand < Command
      # The page size a list reads when no flag names one.
      DEFAULT_LIMIT = DEFAULT_PAGE_SIZE

      # The first page a list reads.
      DEFAULT_PAGE = 1

      # A sort key names a column: letters, digits, underscore or dot.
      SORT_FIELD = /\A[A-Za-z0-9_.]+\z/

      # What the API calls each request type.
      REQUEST_TYPES = %w[print soldering]

      # The request scopes the API understands.
      REQUEST_SCOPES = %w[engineering international dummy medical veteran special]

      # The values `--state` takes for archived fulfillment requests.
      ARCHIVE_STATES = %w[archived active all]

      # The printer types the catalog names.
      PRINTER_TYPES = Dictionary::PRINTER_TYPES

      # The total the current fetch reported, when it is more than the page.
      @total_count : Int32?

      # The web-app page `--web` opens.
      abstract def web_path(options : Options) : String

      # Checks this list's flags, wherever they are used.
      abstract def validate(options : Options) : Nil

      # The records this list reads, once its flags have been validated.
      abstract def records_for(options : Options) : Array(Record)

      # Reads or opens the list. Every flag and `--format` is validated before
      # the API is read, so a bad value never costs a request.
      def run(options : Options, output : IO) : Int32
        validate(options)
        validate_search(options)
        return open_web(options, output) if web?(options)

        formatter = options.formatter
        @total_count = nil
        records = records_for(options)

        formatter.summary output, records.size, @total_count || records.size, resource
        formatter.list output, records

        EXIT_SUCCESS
      end

      # Remembers how many records the endpoint reported in total.
      protected def remember_total(value : Int32) : Nil
        @total_count = value
      end

      # The largest page size the endpoint accepts, or `nil` when it has no cap.
      def max_limit : Int32?
      end

      # Declares the `--limit` flag every paginated list shares. Reading always
      # starts at page one; a larger limit fetches the next pages in the
      # background.
      def setup_limit(parser : OptionParser, flags : Flags) : Nil
        maximum = max_limit || MAX_PAGE_SIZE
        flags.on parser, "--limit=N", "Number of records to fetch (default 30; max #{maximum} per page, larger limits paginate)"
      end

      # Declares the pagination flags of a list that also picks a starting page.
      def setup_pagination(parser : OptionParser, flags : Flags) : Nil
        flags.on parser, "--page=N", "Page to read (default 1)"
        setup_limit parser, flags
      end

      # Declares the `--limit` flag of a list that trims its records locally.
      def setup_local_limit(parser : OptionParser, flags : Flags) : Nil
        flags.on parser, "--limit=N", "Number of records to show (default 30)"
      end

      # Declares the output flags every list shares.
      def setup_output(parser : OptionParser, flags : Flags) : Nil
        flags.on parser, "--web", "Open this list in the DrukArmy web app"
      end

      # Declares the search and sort flags every list shares.
      def setup_search(parser : OptionParser, flags : Flags) : Nil
        flags.on parser, "--query=TEXT", "Search query"
        flags.on parser, "-S TEXT", "--search=TEXT", "Alias for --query", name: "search"
        flags.on parser, "--sort=SORT", "Sort order: FIELD or -FIELD, comma separated"
      end

      # Declares the inclusive date range flags shared by lists that filter by day.
      def setup_dates(parser : OptionParser, flags : Flags) : Nil
        flags.on parser, "--day-start=DATE", "Start date, YYYY-MM-DD"
        flags.on parser, "--day-finish=DATE", "End date, YYYY-MM-DD"
      end

      # The fields `--sort` accepts, or `nil` when any field is allowed.
      def sortable_fields : Array(String)?
      end

      # Whether `--sort` is applied to the records here. A list that sends the
      # sort to the API returns false.
      def sorts_locally? : Bool
        true
      end

      # The API column a display sort field maps to. Most lists use the same
      # name.
      def sort_field_name(field : String) : String
        field
      end

      # The display field a sort key orders locally, when it is an API column
      # name. Most lists use the same name.
      def local_sort_field(field : String) : String
        field
      end

      # The page a list command reads, from `--page` or one. Lists that do not
      # declare `--page` always start at the first page.
      def page_number(options : Options) : Int32
        value = options.flags["page"]?
        return DEFAULT_PAGE unless value

        number = value.to_i32?
        raise UsageError.new("--page needs a positive number") unless number && number > 0

        number
      end

      # The page size a list command reads: `--limit` or 30.
      def page_size(options : Options) : Int32
        optional_positive(options, "limit") || DEFAULT_LIMIT
      end

      # The number of records a local list shows: `--limit` or 30.
      def local_limit(options : Options) : Int32
        optional_positive(options, "limit") || DEFAULT_LIMIT
      end

      # Reads up to `--limit` records from a paginated endpoint, starting at
      # the first page (or the `--page` a list that declares it names). When the
      # limit is larger than one page's cap, subsequent pages are read
      # automatically until the requested count, the API's total count/pages,
      # or a partial or empty page ends the list. With *all*, every page is read
      # so a caller can order the whole result before applying the limit.
      protected def fetch_pages(options : Options, all : Bool = false, & : (Int32, Int32) -> Page) : Array(JSON::Any)
        maximum = max_limit || MAX_PAGE_SIZE
        limit = page_size(options)
        per_page = Math.min(limit, maximum)
        start_page = page_number(options)
        page_number = start_page
        read_before = (start_page - 1).to_i64 * per_page
        records = [] of JSON::Any
        total_count = 0
        first_page = true

        loop do
          page = yield page_number, per_page
          if first_page
            total_count = page.total_count
            remember_total(total_count)
            first_page = false
          end

          records.concat(page.records)
          break if done_reading?(page, page_number, records.size, per_page, limit, total_count, read_before, all)
          break if page_number == Int32::MAX

          page_number += 1
        end

        all ? records : records.first(limit)
      end

      # Whether the pages read so far fill the request or the endpoint.
      private def done_reading?(
        page : Page,
        page_number : Int32,
        read : Int32,
        per_page : Int32,
        limit : Int32,
        total_count : Int32,
        read_before : Int64,
        all : Bool,
      ) : Bool
        return true if !all && read >= limit
        return true if page.records.empty?
        return true if page.records.size < per_page
        return true if page.total_pages > 0 && page_number >= page.total_pages
        return true if total_count > 0 && read_before + read >= total_count

        false
      end

      # The value of *name*, or `nil` when it was not passed.
      def text(options : Options, name : String) : String?
        value = options.flags[name]
        return if value.nil?
        raise UsageError.new("--#{name} needs a value") if value.empty?

        value
      end

      # The value *name* and its *alias_name* agree on.
      def aliased(options : Options, name : String, alias_name : String) : String?
        value = text(options, name)
        other = text(options, alias_name)
        return value || other unless value && other
        return value if value == other

        raise UsageError.new("--#{name} and --#{alias_name} are aliases; pass only one")
      end

      # The search query `--query` or its `--search` alias names.
      def search_query(options : Options) : String?
        aliased(options, "query", "search")
      end

      # The validated `--sort` value in Marten format: `field` or `-field`,
      # comma separated.
      def sort_order(options : Options) : String?
        value = text(options, "sort")
        return unless value

        sort_keys(value).map { |field, descending| descending ? "-#{field}" : field }.join(',')
      end

      # Whether this list takes the shared `--query`/`--search` flags.
      def searchable? : Bool
        true
      end

      # Checks the shared search flags before the API is read.
      def validate_search(options : Options) : Nil
        search_query(options) if searchable?
        sort = sort_order(options)
        return unless sort

        fields = sortable_fields
        return unless fields

        sort.split(',').each do |key|
          field = key.starts_with?('-') ? key[1..] : key
          next if fields.includes?(field)

          raise UsageError.new("--sort has no field #{field.inspect}: pick one of #{fields.join(", ")}")
        end
      end

      # Adds the search and sort the flags name to *filters*.
      def add_search(filters : Hash(String, String), options : Options) : Nil
        add filters, "query", search_query(options)
        add filters, "sort", marten_sort(options)
      end

      # The sort in the API's Marten format: `field` or `-field` for descending,
      # comma separated for several keys.
      def marten_sort(options : Options) : String?
        sort = sort_order(options)
        return unless sort

        sort.split(',').map do |key|
          descending = key.starts_with?('-')
          field = sort_field_name(descending ? key[1..] : key)
          descending ? "-#{field}" : field
        end.join(',')
      end

      # Narrows *records* to the ones matching `--query`, then orders them by
      # `--sort` when the list sorts locally: `field` or `-field`, comma
      # separated, with the leftmost key the most significant. Ties keep their
      # original order in both directions.
      def narrow(records : Array(Record), options : Options) : Array(Record)
        sort_records(filter_query(records, options), options)
      end

      # Keeps the *records* whose any cell contains `--query`, case-insensitively.
      def filter_query(records : Array(Record), options : Options) : Array(Record)
        query = search_query(options)
        return records unless query

        needle = query.downcase
        records.select do |record|
          record.each_value.any?(&.to_s.downcase.includes?(needle))
        end
      end

      # Orders *records* by `--sort` when the list sorts locally.
      def sort_records(records : Array(Record), options : Options) : Array(Record)
        sort = sort_order(options)
        return records unless sort
        return records unless sorts_locally?
        return records if records.empty?

        sort.split(',').reverse_each do |key|
          descending = key.starts_with?('-')
          field = local_sort_field(descending ? key[1..] : key)
          keyed = records.map_with_index { |record, index| {sort_key(record[field]?.to_s), index, record} }
          keyed.sort! do |left, right|
            order = (left[0] <=> right[0]) || 0
            order = -order if descending
            order = (left[1] <=> right[1]) || 0 if order == 0
            order
          end
          records = keyed.map { |entry| entry[2] }
        end
        records
      end

      # Narrows *records* to those whose *field* matches *flag*
      # case-insensitively, when the flag was passed.
      def filter_by(records : Array(Record), options : Options, flag : String, field : String = flag) : Array(Record)
        value = text(options, flag)
        return records unless value

        wanted = value.downcase
        records.select { |record| record[field]?.to_s.downcase == wanted }
      end

      # The comparable key of a cell: numbers order by exact value, everything
      # else case-insensitively. A number leaves its text key blank, so two
      # spellings of the same value (`1` and `01`) tie and keep their order.
      private def sort_key(value : String) : Tuple(Int32, BigDecimal, String)
        number = decimal(value)
        {number ? 0 : 1, number || BigDecimal.new("0"), number ? "" : value.downcase}
      end

      # The number in *value* when it is a plain decimal. Exponent notation is
      # left as text, so a value like `1e1000000` cannot ask for a huge number.
      private def decimal(value : String) : BigDecimal?
        return unless value.size <= 32 && value.matches?(/\A-?[0-9]+(?:\.[0-9]+)?\z/)

        begin
          BigDecimal.new(value)
        rescue InvalidBigDecimalException | ArgumentError
          nil
        end
      end

      # The field and direction of every `--sort` key: `field` or `-field`,
      # comma separated. Anything else is a usage error.
      private def sort_keys(value : String) : Array({String, Bool})
        value.split(',', remove_empty: false).map do |key|
          descending = key.starts_with?('-')
          field = descending ? key[1..] : key
          unless field.matches?(SORT_FIELD)
            raise UsageError.new("--sort must be FIELD or -FIELD, comma separated, not #{value.inspect}")
          end

          {field, descending}
        end
      end

      # The positive number *name* was passed as, or `nil`.
      def optional_positive(options : Options, name : String, maximum : Int32? = nil) : Int32?
        value = text(options, name)
        return unless value

        number = value.to_i32?
        raise UsageError.new("--#{name} needs a positive number") unless number && number > 0

        if maximum && number > maximum
          raise UsageError.new("--#{name} must be at most #{maximum}")
        end

        number
      end

      # The positive id *name* was passed as, or `nil`, up to the API's
      # 64-bit range.
      def optional_id(options : Options, name : String) : Int64?
        value = text(options, name)
        return unless value

        number = value.to_i64?
        raise UsageError.new("--#{name} needs a positive number") unless number && number > 0

        number
      end

      # The boolean *name* was passed as: true for a bare flag or `true`,
      # false for `false`, and `nil` when it was not passed.
      def boolean(options : Options, name : String) : Bool?
        value = options.flags[name]
        return if value.nil?
        return true if value.empty? || value == "true"
        return false if value == "false"

        raise UsageError.new("--#{name} must be true or false")
      end

      # The printer type `--type` names: FDM or SLA, case-insensitively, or the
      # type id 0 or 1.
      def printer_type(options : Options) : String?
        value = text(options, "type")
        return unless value

        type = value.upcase
        return type if PRINTER_TYPES.includes?(type)
        if name = Dictionary.printer_type_name(value)
          return name
        end

        raise UsageError.new("--type must be one of #{PRINTER_TYPES.join(", ")}, or the type id 0 or 1")
      end

      # The value of *name*, checked against *allowed*.
      def choice(options : Options, name : String, allowed : Array(String)) : String?
        value = text(options, name)
        return unless value
        return value if allowed.includes?(value)

        raise UsageError.new("--#{name} must be one of #{allowed.join(", ")}")
      end

      # The `YYYY-MM-DD` date *name* was passed as, or `nil`.
      def date(options : Options, name : String) : String?
        value = text(options, name)
        return unless value

        unless value.matches?(/\A\d{4}-\d{2}-\d{2}\z/)
          raise UsageError.new("--#{name} must be a date like YYYY-MM-DD")
        end

        begin
          Time.parse(value, "%F", Time::Location::UTC)
        rescue Time::Format::Error | ArgumentError
          raise UsageError.new("--#{name} must be a date like YYYY-MM-DD")
        end

        value
      end

      # The validated `--day-start` and `--day-finish` values, or `nil` without
      # the flag. A range that starts after it ends is a usage error.
      def day_range(options : Options) : {String?, String?}
        start = date(options, "day-start")
        finish = date(options, "day-finish")
        if start && finish && start > finish
          raise UsageError.new("--day-start must not be after --day-finish")
        end

        {start, finish}
      end

      # Adds the date range to *filters* under the API's names. With *day_finish*
      # also send `day_finish` for the endpoint that declares it but reads `day_end`.
      def add_dates(filters : Hash(String, String), options : Options, *, day_finish : Bool = false) : Nil
        start, finish = day_range(options)
        add filters, "day_start", start
        add filters, "day_end", finish
        add filters, "day_finish", finish if day_finish
      end

      # Adds *name* to *filters* when *value* is not `nil`.
      def add(filters : Hash(String, String), name : String, value : String?) : Nil
        filters[name] = value if value
      end

      # Adds the boolean *name* to *filters* as `true` or `false`.
      def add(filters : Hash(String, String), name : String, value : Bool?) : Nil
        filters[name] = value.to_s unless value.nil?
      end

      # Whether `--web` was passed.
      def web?(options : Options) : Bool
        options.flags.set?("web")
      end

      # Opens this list's web page, or prints its URL when the output is not a
      # terminal.
      def open_web(options : Options, output : IO) : Int32
        url = "#{options.web_url}#{web_path(options)}"

        unless output.is_a?(IO::FileDescriptor) && output.tty?
          output.puts url
          return EXIT_SUCCESS
        end

        opener = {% if flag?(:darwin) %} "open" {% else %} "xdg-open" {% end %}
        begin
          status = Process.run(
            opener,
            [url],
            output: Process::Redirect::Close,
            error: Process::Redirect::Close,
          )
          output.puts url unless status.success?
        rescue File::NotFoundError
          output.puts url
        end

        EXIT_SUCCESS
      end
    end
  end
end
