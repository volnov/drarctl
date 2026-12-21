require "option_parser"
require "time"

require "./command"

module Drar
  module CLI
    # A command that reads records from a list endpoint.
    #
    # It owns the flags every list shares (`--page`, `--limit`, the
    # `--per-page` alias and `--web`) and the readers that turn flags into API
    # parameters. A subclass declares its own flags in `#setup`, names its web
    # page, and builds its filters from them.
    abstract class ListCommand < Command
      # The page size a list reads when no flag names one.
      DEFAULT_LIMIT = DEFAULT_PAGE_SIZE

      # The first page a list reads.
      DEFAULT_PAGE = 1

      # What the API calls each request type.
      REQUEST_TYPES = %w[print soldering]

      # The request scopes the API understands.
      REQUEST_SCOPES = %w[engineering international dummy medical veteran special]

      # The values `--state` takes for archived fulfillment requests.
      ARCHIVE_STATES = %w[archived active all]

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

      # Declares the flags every paginated list shares.
      def setup_pagination(parser : OptionParser, flags : Flags) : Nil
        flags.on parser, "--page=N", "Page to read (default 1)"
        flags.on parser, "--limit=N", "Number of records to fetch (default 30)"
        flags.on parser, "--per-page=N", "Alias for --limit (default 30)"
      end

      # Declares the output flags every list shares.
      def setup_output(parser : OptionParser, flags : Flags) : Nil
        flags.on parser, "--web", "Open this list in the DrukArmy web app"
      end

      # The page a list command reads, from `--page` or one.
      def page_number(options : Options) : Int32
        positive(options, "page", DEFAULT_PAGE)
      end

      # The page size a list command reads: `--limit`, its `--per-page` alias,
      # or 30.
      def page_size(options : Options) : Int32
        limit = optional_positive(options, "limit", max_limit)
        per_page = optional_positive(options, "per-page", max_limit)

        if limit && per_page && limit != per_page
          raise UsageError.new("--limit and --per-page are aliases; pass only one")
        end

        limit || per_page || DEFAULT_LIMIT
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

      # The positive number *name* was passed as, or *default*.
      def positive(options : Options, name : String, default : Int32) : Int32
        optional_positive(options, name) || default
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

      # The boolean *name* was passed as: true for a bare flag or `true`,
      # false for `false`, and `nil` when it was not passed.
      def boolean(options : Options, name : String) : Bool?
        value = options.flags[name]
        return if value.nil?
        return true if value.empty? || value == "true"
        return false if value == "false"

        raise UsageError.new("--#{name} must be true or false")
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
