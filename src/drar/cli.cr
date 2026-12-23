require "log"

require "../drar"

require "./cli/command"
require "./cli/resource"
require "./cli/options"
require "./cli/help"
require "./cli/completion"
require "./cli/commands"

module Drar
  # The `drarctl` terminal client.
  module CLI
    extend self

    EXIT_SUCCESS      =   0
    EXIT_FAILURE      =   1
    EXIT_USAGE        =   2
    EXIT_UNAUTHORIZED =   4
    EXIT_UNHANDLED    = 255

    # The first line of `drarctl help`.
    DESCRIPTION = "Work with DrukArmy from the command line."

    HELP_WORD       = "help"
    INFO_WORD       = "info"
    VERSION_WORD    = "version"
    COMPLETION_WORD = "completion"

    # The registry: nothing else knows what the binary ships with.
    COMMANDS = [] of Command

    RESOURCES = [] of Resource

    # Not a `Drar::Error`: nothing was requested, so the run ends with
    # `EXIT_USAGE`.
    class UsageError < Exception
    end

    # The API refused the credentials that were passed.
    class RefusedCredentialError < Exception
    end

    # What `EXIT_UNAUTHORIZED` reads like when the API refused the credentials.
    def self.refused_message(api_url : String? = nil) : String
      refused = api_url ? "#{api_url} refused the credentials" : "the API refused the credentials"

      "drarctl: #{refused}.\n" \
      "Run 'drarctl auth login' to sign in again."
    end

    # Called at the bottom of a command file, so requiring it is all it takes
    # to make the command reachable.
    def register(command : Command) : Nil
      COMMANDS << command
    end

    # Called by the `resource.cr` of a folder under `src/drar/cli/commands/`.
    def register_resource(resource : Resource) : Nil
      RESOURCES << resource
    end

    # Runs one invocation and returns its exit code. It raises nothing.
    #
    # A run with no arguments on a terminal opens the `drarctl>` shell; one
    # with no arguments anywhere else prints the program help.
    def run(
      args : Array(String) = ARGV,
      output : IO = STDOUT,
      error : IO = STDERR,
      env : Hash(String, String) = ENV.to_h,
      commands : Array(Command) = COMMANDS,
      input : IO = STDIN,
      session : Session? = nil,
    ) : Int32
      session ||= Session.open(env, input, error)

      return shell(output, error, env, commands, input, session) if args.empty? && terminal?(input)

      invoke args, output, error, env, commands, input, session
    end

    # The `drarctl>` shell: every line is dispatched through the same registry
    # and shares one session, so one `auth login` keeps the following commands
    # signed in.
    def shell(
      output : IO,
      error : IO,
      env : Hash(String, String),
      commands : Array(Command),
      input : IO,
      session : Session,
    ) : Int32
      error.puts "Type 'help' for the commands. 'exit' or Ctrl-D leaves the shell."

      loop do
        error.print "drarctl> "
        error.flush

        line = input.gets
        break unless line

        line = line.strip
        next if line.empty?
        break if %w[exit quit].includes?(line)

        args = parse_line(line)
        code = invoke(args, output, error, env, commands, input, session)
        error.puts "(exit #{code})" unless code == EXIT_SUCCESS
      end

      EXIT_SUCCESS
    end

    private def parse_line(line : String) : Array(String)
      Process.parse_arguments(line)
    rescue ArgumentError
      line.split
    end

    # Runs one invocation, turning every failure into a message on *error* and
    # a code.
    private def invoke(
      args : Array(String),
      output : IO,
      error : IO,
      env : Hash(String, String),
      commands : Array(Command),
      input : IO,
      session : Session,
    ) : Int32
      dispatch args, output, error, env, commands, input, session
    rescue ex : UsageError
      error.puts "drarctl: #{ex.message}"
      EXIT_USAGE
    rescue ex : Drar::MissingCredentialError
      error.puts "drarctl: #{ex.message}"
      EXIT_UNAUTHORIZED
    rescue ex : RefusedCredentialError
      error.puts ex.message
      EXIT_UNAUTHORIZED
    rescue Drar::UnauthorizedError
      error.puts refused_message
      EXIT_UNAUTHORIZED
    rescue ex : Drar::Error
      error.puts format_error(ex, args, env)
      EXIT_FAILURE
    rescue ex : Exception
      error.puts "drarctl: #{ex.class}: #{ex.message}"
      EXIT_UNHANDLED
    end

    # The stderr text for *ex*: field validation errors name the action and
    # list one bullet per field; other errors show the API's message.
    private def format_error(ex : Drar::Error, args : Array(String), env : Hash(String, String)) : String
      words = Options.positional(args, env)
      action = words.size >= 2 ? "#{words[0]} #{words[1]}" : nil
      format_error ex, action, nil, nil, false
    end

    # The stderr text for a command that already knows its parsed flags.
    private def format_error(ex : Drar::Error, command : Command, options : Options) : String
      action = "#{command.resource} #{command.action}"
      format_error ex, action, command, options.flags, options.verbose?
    end

    private def format_error(
      ex : Drar::Error,
      action : String?,
      command : Command?,
      flags : Flags?,
      verbose : Bool,
    ) : String
      fields = ex.field_errors
      return "drarctl: #{ex.message}" if fields.empty?

      headline = action ? "#{action}: the server rejected these values" : "the server rejected these values"
      lines = ["drarctl: #{headline}"]
      fields.each { |field, message| lines << "* #{field_label(field, command, flags, verbose)}: #{message}" }
      lines.join("\n")
    end

    # The flag a server field error names, with the value the run passed and
    # the API field when the flag does not already spell it.
    private def field_label(field : String, command : Command?, flags : Flags?, verbose : Bool) : String
      flag = command.try(&.field_flag(field))
      flag = nil if flag && flags && !flags.declared?(flag)
      return field unless flag

      label = "--#{flag}"
      value = flags.try(&.passed_value(flag))
      label += "=#{value}" if value && !value.empty?
      label += " (#{field})" if verbose || flag != field.tr("_", "-")
      label
    end

    # Resource and action are the first two words that are not flags.
    private def dispatch(
      args : Array(String),
      output : IO,
      error : IO,
      env : Hash(String, String),
      commands : Array(Command),
      input : IO,
      session : Session,
    ) : Int32
      words = Options.positional(args, env)
      command = commands.find { |candidate| candidate.resource == words[0]? && candidate.action == words[1]? }

      options = Options.parse(args, env, command, session, input, error)
      words = options.args
      trace options, error
      help = Help.new(commands, env, RESOURCES)

      if code = meta_command(options, output, help, commands, words)
        return code
      end

      resource = words[0]
      action = words[1]?

      if commands.none? { |candidate| candidate.resource == resource }
        raise UsageError.new("unknown resource #{resource.inspect}: run 'drarctl --help' for the list")
      end

      if action.nil?
        raise UsageError.new("#{resource} needs an action: run 'drarctl #{resource} --help' for the list") unless options.help?

        help.resource output, resource
        return EXIT_SUCCESS
      end

      if command.nil?
        raise UsageError.new("unknown action #{action.inspect} for #{resource}: run 'drarctl #{resource} --help' for the list")
      end

      if options.help?
        help.action output, command
        return EXIT_SUCCESS
      end

      check_arguments command, options.arguments

      execute command, options, output, error
    end

    # Handles the words that stand on their own — `--version`, no word at all,
    # `help`, `info` and `version` — and answers `nil` when a command word was
    # named.
    private def meta_command(
      options : Options,
      output : IO,
      help : Help,
      commands : Array(Command),
      words : Array(String),
    ) : Int32?
      resource = words[0]?
      action = words[1]?

      if options.version?
        version output
        return EXIT_SUCCESS
      end

      if resource.nil?
        help.program output
        return EXIT_SUCCESS
      end

      return help_page(help, output, commands, words[1..]) if resource == HELP_WORD

      if resource == COMPLETION_WORD
        return completion(options, output, commands, action, words[2..]?)
      end

      if code = handle_info(options, output, resource, action)
        return code
      end

      if resource == VERSION_WORD
        raise UsageError.new("version takes no action") if action

        version output
        return EXIT_SUCCESS
      end

      nil
    end

    # Counts *arguments* against what *command* declared it takes.
    def check_arguments(command : Command, arguments : Array(String)) : Nil
      named = "#{command.resource} #{command.action}"

      case command.arity
      in .none?
        raise UsageError.new("#{named} takes no arguments") unless arguments.empty?
      in .one?
        raise UsageError.new("#{named} needs one argument") if arguments.empty?
        raise UsageError.new("#{named} takes one argument") if arguments.size > 1
      in .list?
        raise UsageError.new("#{named} needs at least one argument") if arguments.empty?
      end
    end

    private def execute(command : Command, options : Options, output : IO, error : IO) : Int32
      # Resolve the format first: a bad --format must not let a command read
      # or change anything it cannot print. A command that answers in plain
      # text, or a list opening the web app, does not use it.
      web = options.flags.declared?("web") && options.flags.set?("web")
      options.formatter if command.formats_output? && !web
      command.run options, output
    rescue ex : Drar::UnauthorizedError
      raise RefusedCredentialError.new(refused_message(options.api_url), cause: ex)
    rescue ex : Drar::MissingCredentialError
      raise ex
    rescue ex : Drar::Error
      error.puts format_error(ex, command, options)
      EXIT_FAILURE
    end

    private def version(output : IO) : Nil
      output.puts "drarctl #{VERSION_WORD} #{Drar.version_string}"
    end

    # Writes the completion script for *shell*, or says how to ask for one.
    private def completion(
      options : Options,
      output : IO,
      commands : Array(Command),
      shell : String?,
      extra : Array(String)?,
    ) : Int32
      if options.help?
        completion_help output
        return EXIT_SUCCESS
      end

      raise UsageError.new("completion needs a shell: #{Completion::SHELLS.join(", ")}") unless shell
      raise UsageError.new("completion takes one shell") if extra && !extra.empty?

      output.puts Completion.new(commands, RESOURCES).script(shell)
      EXIT_SUCCESS
    end

    private def completion_help(output : IO) : Nil
      output.puts "Usage: drarctl completion <shell>"
      output.puts
      output.puts "Write a shell completion script to stdout."
      output.puts
      output.puts "Shells: #{Completion::SHELLS.join(", ")}"
      output.puts
      output.puts "Run 'drarctl help completion' for installation instructions."
    end

    # Runs the `info` word, or answers `nil` when another word was named.
    private def handle_info(options : Options, output : IO, resource : String?, action : String?) : Int32?
      return unless resource == INFO_WORD
      raise UsageError.new("info takes no action") if action

      if options.help?
        info_help output
      else
        info options, output
      end

      EXIT_SUCCESS
    end

    # Writes the current session, tokens included. Nothing is requested: this
    # is what the process holds, read from the session file when it has one.
    private def info(options : Options, output : IO) : Nil
      session = options.session

      record = Record{
        "signed_in"     => session.access_token ? "yes" : "no",
        "api_url"       => options.api_url,
        "client_id"     => session.client_id,
        "access_token"  => session.access_token,
        "refresh_token" => session.refresh_token,
        "expires_at"    => session.expires_at.try(&.to_s),
        "expired"       => session.expired? ? "yes" : "no",
      }

      options.formatter.single output, record
    end

    private def info_help(output : IO) : Nil
      output.puts "Usage: drarctl info"
      output.puts
      output.puts "Show the current session's API URL, tokens and expiry."
      output.puts
      output.puts "Tokens are printed in full. They come from the stored session or DRAR_ACCESS_TOKEN."
    end

    # Points the library logger at *error*, silenced or tracing everything.
    private def trace(options : Options, error : IO) : Nil
      level = options.verbose? ? Log::Severity::Trace : Log::Severity::None
      Log.setup(level, Log::IOBackend.new(error, dispatcher: Log::DispatchMode::Direct))
      options.session.file.try do |file|
        Log.trace { "Session file=#{file.path}" }
      end
    end

    # What `drarctl help` shows.
    private def help_page(help : Help, output : IO, commands : Array(Command), words : Array(String)?) : Int32
      if words.nil? || words.empty?
        help.program output
        return EXIT_SUCCESS
      end

      raise UsageError.new("help takes a resource or a topic at most: run 'drarctl help'") if words.size > 1

      word = words[0]

      if help.topic?(word)
        help.topic output, word
        return EXIT_SUCCESS
      end

      if word == INFO_WORD
        info_help output
        return EXIT_SUCCESS
      end

      known = commands.any? { |command| command.resource == word }
      raise UsageError.new("unknown resource or topic #{word.inspect}: run 'drarctl help' for the list") unless known

      help.resource output, word
      EXIT_SUCCESS
    end

    # Only a file descriptor can tell whether somebody is there to type.
    private def terminal?(input : IO) : Bool
      input.is_a?(IO::FileDescriptor) && input.tty?
    end
  end
end
