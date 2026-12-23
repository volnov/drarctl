module Drar
  module CLI
    # The help output at three widths: the whole program, one resource, or one
    # action.
    class Help
      TOPICS = [
        {
          name:    "exit-codes",
          summary: "What the codes drarctl exits with mean",
          body:    <<-TEXT,
            drarctl follows the usual shell convention: 0 is success, anything else is not.

              0    The command did what it said
              1    The API refused, or the command failed on its own terms
              2    An unknown command, a bad flag, or the wrong number of arguments
              4    The credentials were missing, expired, or the API refused them
              255  Anything unhandled

            A script that only cares whether the command worked tests for 0. One that
            retries tells 4 apart, since a token is what it needs, not another request.
            TEXT
        },
        {
          name:    "cache",
          summary: "How API responses are cached",
          body:    <<-TEXT,
            API GET responses are kept on disk and reused while their HTTP headers
            say they are fresh (Cache-Control max-age, Expires, Age and Date). A
            stale answer with an ETag is checked with a conditional request.
            no-store and no-cache are honored, and a mutation drops the entries
            for the resource it changed. Entries belong to one API URL and one
            set of credentials.

            The cache lives under $XDG_CACHE_HOME/drarctl, or ~/.cache/drarctl.
            DRAR_CACHE_DIR moves it and DRAR_CACHE_TTL sets the fallback lifetime
            in seconds; 0 disables the cache. With --verbose every lookup names its
            file and says hit, miss, revalidate or invalidate. Printer types (FDM,
            SLA) and filament sizes are built in, so they are never fetched.

            Delete the directory to force a fresh read at any time.
            TEXT
        },
        {
          name:    "completion",
          summary: "How to install shell completion",
          body:    <<-TEXT,
            drarctl writes completion scripts for zsh, bash and fish:

              drarctl completion zsh  > ~/.zsh/completions/_drarctl
              drarctl completion bash > ~/.local/share/bash-completion/completions/drarctl
              drarctl completion fish > ~/.config/fish/completions/drarctl.fish

            Or source one for the current shell only:

              source <(drarctl completion zsh)

            The scripts complete every command, action and flag, and name each
            command's positional arguments.
            TEXT
        },
      ]

      def initialize(
        @commands : Array(Command),
        @env : Hash(String, String) = ENV.to_h,
        @resources : Array(Resource) = RESOURCES,
      )
      end

      # Writes the program help.
      def program(io : IO) : Nil
        io.puts DESCRIPTION
        io.puts
        io.puts "USAGE"
        io.puts "  drarctl <command> <subcommand> [flags]"

        listed = listed_resources
        unless listed.empty?
          io.puts
          io.puts "COMMANDS"
          lines io, listed.map { |resource| {"#{resource.name}:", resource.summary} }
        end

        io.puts
        io.puts "OTHER COMMANDS"
        lines io, [
          {"#{INFO_WORD}:", "Show the current session's API URL, tokens and expiry"},
          {"#{VERSION_WORD}:", "Print the version, and what it was built from"},
          {"#{COMPLETION_WORD}:", "Generate shell completion scripts"},
        ]

        io.puts
        io.puts "HELP TOPICS"
        lines io, TOPICS.map { |topic| {"#{topic[:name]}:", topic[:summary]} }

        io.puts
        io.puts "GLOBAL OPTIONS"
        io.puts Options.new(@env).global_parser

        io.puts
        io.puts "LEARN MORE"
        io.puts "  Use `drarctl help <topic>` to read one of the topics above."
      end

      # Writes the topic *name*.
      def topic(io : IO, name : String) : Nil
        found = TOPICS.find { |candidate| candidate[:name] == name }
        return unless found

        io.puts found[:summary]
        io.puts
        io.puts found[:body]
      end

      def topic?(name : String) : Bool
        TOPICS.any? { |topic| topic[:name] == name }
      end

      # Writes the actions registered under *name*.
      def resource(io : IO, name : String) : Nil
        summary = declared(name)
        io.puts summary if summary
        io.puts
        io.puts "USAGE"
        io.puts "  drarctl #{name} <command> [flags]"

        listed = actions(name)
        unless listed.empty?
          io.puts
          io.puts "COMMANDS"
          entries = [] of Tuple(String, String)
          listed.each { |command| entries << {"#{command.action}:", command.summary} }
          lines io, entries
        end

        io.puts
        io.puts "GLOBAL OPTIONS"
        io.puts Options.new(@env).global_parser

        io.puts
        io.puts "LEARN MORE"
        io.puts "  Use `drarctl <command> <subcommand> --help` for more information about a command."
      end

      # Writes *command*'s summary and the flags it takes: its own first, then
      # the global ones.
      def action(io : IO, command : Command) : Nil
        usage = "Usage: drarctl #{command.resource} #{command.action}"
        arguments = command.usage_arguments
        usage += " #{arguments}" unless arguments.empty?
        io.puts "#{usage} [flags]"
        io.puts
        io.puts command.summary

        options = Options.new(@env)
        own = options.command_parser(command).to_s
        unless own.empty?
          io.puts
          io.puts "#{command.resource.upcase} #{command.action.upcase} OPTIONS"
          io.puts own
        end

        io.puts
        io.puts "GLOBAL OPTIONS"
        io.puts options.global_parser

        examples = command.examples
        unless examples.empty?
          io.puts
          io.puts "EXAMPLES"
          examples.each { |example| io.puts "  $ #{example}" }
        end
      end

      private def listed_resources : Array(Resource)
        @resources.select { |resource| @commands.any? { |command| command.resource == resource.name } }
      end

      private def declared(name : String) : String?
        @resources.find { |resource| resource.name == name }.try &.summary
      end

      private def actions(resource : String) : Array(Command)
        @commands.select { |command| command.resource == resource }
      end

      private def lines(io : IO, entries : Array(Tuple(String, String))) : Nil
        width = 0
        entries.each { |name, _summary| width = Math.max(width, name.size) }
        entries.each { |name, summary| io.puts "  #{name.ljust(width)}   #{summary}" }
      end
    end
  end
end
