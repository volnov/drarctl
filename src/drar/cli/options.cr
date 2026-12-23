require "option_parser"
require "uri"

require "../client"
require "../cache"
require "../session"
require "./flags"
require "./formatters"

module Drar
  module CLI
    # The flags of one invocation, resolved against the environment: a flag
    # beats its variable.
    class Options
      ENV_API_URL   = "DRAR_API_URL"
      ENV_WEB_URL   = "DRAR_WEB_URL"
      ENV_CLIENT_ID = "DRAR_CLIENT_ID"
      ENV_SCOPE     = "DRAR_SCOPE"
      ENV_FORMAT    = "DRAR_FORMAT"
      # The base URL, from `--api-url` or `DRAR_API_URL`.
      getter api_url : String

      # The web app base URL `--web` opens, from `DRAR_WEB_URL` or the public one.
      getter web_url : String

      # The public OAuth client id `auth login` uses, from its `--client-id`
      # flag or `DRAR_CLIENT_ID`.
      def client_id : String?
        value = @flags["client-id"]?
        return value.presence if value

        @env[ENV_CLIENT_ID]?.presence
      end

      # The scopes `auth login` asks for, from its `--scope` flag,
      # `DRAR_SCOPE` or the default.
      def scope : String
        value = @flags["scope"]?
        return DEFAULT_SCOPE if value == ""

        value || @env[ENV_SCOPE]?.presence || DEFAULT_SCOPE
      end

      # What was not a flag: the resource, the action, then the arguments.
      getter args : Array(String)

      # The flags of the command this run names.
      getter flags : Flags

      # The output format, from `--format` or `DRAR_FORMAT`.
      getter format : String

      # Whether color was forced on (`--color`) or off (`--no-color`); `nil`
      # leaves it automatic from the environment and stdout terminal.
      getter color : Bool?
      # Whether `--verbose` asked the client to trace what it does.
      getter? verbose : Bool

      # Whether `--insecure` asked the client to skip TLS certificate checks.
      getter? insecure : Bool

      # Whether `-h` or `--help` was passed.
      getter? help : Bool

      # Whether `--version` was passed.
      getter? version : Bool

      # The tokens this run uses. Shared by a shell, built from the
      # environment by a one-shot run.
      getter session : Session

      # The IO `auth login` reads an answer from.
      getter input : IO

      # The IO a prompt is written to.
      getter error : IO

      @client : Client?
      @cache : Cache?

      def initialize(
        @env : Hash(String, String) = ENV.to_h,
        session : Session? = nil,
        @input : IO = STDIN,
        @error : IO = STDERR,
      )
        @args = [] of String
        @flags = Flags.new(@env)
        @help = false
        @version = false
        @verbose = false
        @insecure = false
        @api_url = @env[ENV_API_URL]?.presence || DEFAULT_API_URL
        @web_url = (@env[ENV_WEB_URL]?.presence || DEFAULT_WEB_URL).rstrip("/")
        @format = @env[ENV_FORMAT]?.presence || Formatter::DEFAULT
        @color = nil
        @session = session || Session.from_env(@env)
      end

      # Parses *args* against *env*, with *command*'s own flags on top of the
      # global ones.
      def self.parse(
        args : Array(String),
        env : Hash(String, String) = ENV.to_h,
        command : Command? = nil,
        session : Session? = nil,
        input : IO = STDIN,
        error : IO = STDERR,
      ) : Options
        options = new(env, session, input, error)
        options.parser(command).parse args.dup
        options
      end

      # The words of *args* that are not a flag nor the value of one.
      def self.positional(args : Array(String), env : Hash(String, String) = ENV.to_h) : Array(String)
        options = new(env)
        parser = options.parser
        parser.invalid_option { }
        parser.missing_option { }
        parser.parse args.dup
        options.args
      end

      # The command's own arguments: `#args` without the resource and action.
      def arguments : Array(String)
        args[2..]? || [] of String
      end

      # The parser for this invocation: *command*'s own flags, then the global
      # ones.
      def parser(command : Command? = nil) : OptionParser
        build_parser do |parser|
          command.try &.setup(parser, @flags)
          setup_global(parser)
        end
      end

      # The parser that declares only the global flags, for the help sections.
      def global_parser : OptionParser
        build_parser { |parser| setup_global(parser) }
      end

      # The parser that declares only *command*'s own flags, for the help
      # sections.
      def command_parser(command : Command) : OptionParser
        build_parser { |parser| command.setup(parser, @flags) }
      end

      private def build_parser(&) : OptionParser
        # A flag with an optional value, such as `--archived [BOOL]`, reads it
        # only when it is attached (`--archived=false`), never from the next
        # word: the next word may be another flag or a command argument.
        OptionParser.new(gnu_optional_args: true) do |parser|
          yield parser

          parser.invalid_option { |flag| raise UsageError.new("unknown flag #{flag}") }
          parser.missing_option { |flag| raise UsageError.new("#{flag} needs a value") }
          parser.unknown_args { |args, after_dash| @args = args + after_dash }
        end
      end

      # Declares the flags every command shares.
      private def setup_global(parser : OptionParser) : Nil
        global(parser, "--api-url=URL", "API base URL (#{ENV_API_URL})") do |value|
          @api_url = value.presence || DEFAULT_API_URL
        end
        global(parser, "--format=FORMAT", "Render the records as #{Formatter.names.join(", ")} (#{ENV_FORMAT})") do |value|
          @format = value
        end
        global(parser, "--color", "Colorize text output (default on a terminal)") do
          @color = true
        end
        global(parser, "--no-color", "Do not colorize text output") do
          @color = false
        end
        global(parser, "--verbose", "Trace requests and responses, including raw error bodies, with credentials redacted, to stderr") do
          @verbose = true
        end
        global(parser, "--insecure", "Skip TLS certificate verification (local development only)") do
          @insecure = true
        end
        global(parser, "-h", "--help", "Show help for the program, a resource, or one action") do
          @help = true
        end
        global(parser, "--version", "Print the version, and what it was built from") do
          @version = true
        end
      end

      # Declares one global flag and remembers its spelling for completion.
      private def global(parser : OptionParser, spelling : String, description : String, &block : String ->) : Nil
        @flags.remember spelling, description
        parser.on(spelling, description, &block)
      end

      # Declares one global flag written two ways, remembering both.
      private def global(parser : OptionParser, short : String, long : String, description : String, &block : String ->) : Nil
        @flags.remember short, description
        @flags.remember long, description
        parser.on(short, long, description, &block)
      end

      # The formatter `#format` names.
      #
      # Raises `UsageError` for a name no format answers to. Asked for where
      # records are rendered, so `drarctl help` works with a stale variable.
      def formatter : Formatter
        result = Formatter.for?(@format) ||
                 raise UsageError.new("unknown format #{@format.inspect}: pick one of #{Formatter.names.join(", ")}")

        if result.is_a?(TextFormatter)
          result.color_mode = color_mode
          result.env = @env
        end
        result
      end

      # The color mode `#color` names, as `TextFormatter` reads it.
      def color_mode : String
        case @color
        when true  then "always"
        when false then "never"
        else            "auto"
        end
      end

      # The client for this invocation, built on first use and kept.
      def client : Client
        @client ||= begin
          Client.new(api_url, session, insecure: @insecure, cache: cache)
        rescue ex : URI::Error | ArgumentError
          raise UsageError.new("--api-url is not a usable URL: #{api_url.inspect} (#{ex.message})")
        end
      end

      # The catalog cache for this invocation, built on first use and kept.
      def cache : Cache
        @cache ||= Cache.from_env(@env)
      end
    end
  end
end
