require "minitest/autorun"

require "./cli"
require "./cli/test_helper"
require "./fake/tls_server"

# :nodoc:
class CLITest < Minitest::Test
  include Drar::CLI::TestHelper

  def no_env : Hash(String, String)
    Hash(String, String).new
  end

  def test_the_shipped_commands_are_registered
    names = Drar::CLI::COMMANDS.map { |command| "#{command.resource} #{command.action}" }

    {
      {"auth", "login"},
      {"auth", "me"},
      {"auth", "logout"},
      {"requests", "list"},
      {"requests", "get"},
      {"fulfillment-requests", "list"},
      {"fulfillment-requests", "get"},
      {"fulfillment-requests", "update"},
      {"fulfillment-requests", "upload"},
      {"fulfillment-requests", "remove"},
      {"fulfillment-reports", "list"},
      {"fulfillment-reports", "get"},
      {"fulfillment-reports", "create"},
      {"fulfillment-reports", "update"},
      {"fulfillment-reports", "upload"},
      {"fulfillment-reports", "remove"},
    }.each do |pair|
      assert_includes names, pair.join(" ")
    end

    refute_includes names, "fulfillment-requests attach-image"
    refute_includes names, "fulfillment-requests remove-image"
    refute_includes names, "fulfillment-reports attach-image"
    refute_includes names, "fulfillment-reports remove-image"
  end

  def test_the_shipped_resources_are_registered
    names = Drar::CLI::RESOURCES.map(&.name)

    assert_includes names, "auth"
    assert_includes names, "requests"
    assert_includes names, "fulfillment-requests"
    assert_includes names, "fulfillment-reports"
  end

  def test_the_arguments_name_a_shipped_command
    with_server do |server|
      code, output, error = run_cli(["requests", "list"], api_env(server))

      assert_equal 0, code
      assert_includes output, "Tourniquet"
      assert_empty error
    end
  end

  def test_an_unknown_resource_is_a_usage_error
    code, output, error = run_cli(["nothing", "list"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match "unknown resource", error
    assert_match "drarctl --help", error
  end

  def test_an_unknown_action_is_a_usage_error
    code, output, error = run_cli(["requests", "fly"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match "unknown action", error
    assert_match "drarctl requests --help", error
  end

  def test_a_resource_without_an_action_is_a_usage_error
    code, output, error = run_cli(["requests"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match "requests needs an action", error
  end

  def test_an_unknown_flag_is_a_usage_error
    code, output, error = run_cli(["requests", "list", "--colour"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match "--colour", error
  end

  def test_the_per_page_flag_is_an_unknown_flag_for_a_list
    code, output, error = run_cli(["requests", "list", "--per-page=5"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_includes error, "unknown flag --per-page"
  end

  def test_requests_scope_rejects_an_auth_scope
    code, output, error = run_cli(["requests", "list", "--scope=user"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match "--scope must be one of", error
  end

  def test_the_client_id_flag_is_only_for_auth_login
    code, output, error = run_cli(["requests", "list", "--client-id=client-42"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match "unknown flag --client-id", error
  end

  def test_the_program_help_lists_the_resources_and_the_topics
    code, output, error = run_cli(["help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, Drar::CLI::DESCRIPTION
    assert_includes output, "USAGE\n  drarctl <command> <subcommand> [flags]"
    assert_includes output, "\nCOMMANDS\n"
    assert_includes output, "  auth:"
    assert_includes output, "  requests:"
    assert_includes output, "  fulfillment-requests:"
    assert_includes output, "  fulfillment-reports:"
    assert_includes output, "OTHER COMMANDS"
    assert_includes output, "  version:"
    assert_includes output, "HELP TOPICS"
    assert_includes output, "  exit-codes:"
    assert_heading output, "GLOBAL OPTIONS"
    refute_includes output, "GENERAL OPTIONS"
    assert_includes output, "LEARN MORE"
  end

  def test_the_program_help_lists_the_global_options
    _code, output, _error = run_cli(["--help"], no_env)

    assert_includes output, "--api-url=URL"
    assert_includes output, "DRAR_API_URL"
    refute_includes output, "--client-id=UUID"
    refute_includes output, "DRAR_CLIENT_ID"
    refute_includes output, "--scope=SCOPES"
    refute_includes output, "DRAR_SCOPE"
    assert_includes output, "--format=FORMAT"
    assert_includes output, "DRAR_FORMAT"
    assert_includes output, "--verbose"
    assert_includes output, "-h, --help"
    assert_includes output, "--version"
  end

  def test_the_program_help_lists_the_insecure_flag
    code, output, error = run_cli(["--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "--insecure"
  end

  def test_the_action_help_lists_the_insecure_flag
    code, output, error = run_cli(["requests", "list", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "--insecure"
  end

  def test_auth_login_help_lists_the_scope_flag_under_its_own_heading
    code, output, error = run_cli(["auth", "login", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_heading output, "AUTH LOGIN OPTIONS"
    assert_includes output, "--scope=SCOPES"
    assert_includes output, "DRAR_SCOPE"
    assert flag_line_index(output, "--scope=SCOPES") > flag_line_index(output, "AUTH LOGIN OPTIONS")
    assert flag_line_index(output, "--scope=SCOPES") < flag_line_index(output, "GLOBAL OPTIONS")
  end

  def test_requests_list_help_does_not_list_the_auth_scope_flag
    code, output, error = run_cli(["requests", "list", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    refute_includes output, "--scope=SCOPES"
    refute_includes output, "DRAR_SCOPE"
  end

  def test_auth_login_help_lists_the_client_id_flag_under_its_own_heading
    code, output, error = run_cli(["auth", "login", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_heading output, "AUTH LOGIN OPTIONS"
    assert_includes output, "--client-id=UUID"
    assert_includes output, "DRAR_CLIENT_ID"
    assert flag_line_index(output, "--client-id=UUID") > flag_line_index(output, "AUTH LOGIN OPTIONS")
    assert flag_line_index(output, "--client-id=UUID") < flag_line_index(output, "GLOBAL OPTIONS")
  end

  def test_requests_list_help_does_not_list_the_client_id_flag
    code, output, error = run_cli(["requests", "list", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    refute_includes output, "--client-id"
    refute_includes output, "DRAR_CLIENT_ID"
  end

  def test_the_insecure_flag_leaves_an_http_request_working
    with_server do |server|
      code, output, error = run_cli(["requests", "list", "--insecure"], api_env(server))

      assert_equal 0, code
      assert_includes output, "Tourniquet"
      assert_empty error
    end
  end

  def test_a_global_insecure_flag_before_the_resource_still_runs_the_command
    with_server do |server|
      code, output, error = run_cli(["--insecure", "requests", "list"], api_env(server))

      assert_equal 0, code
      assert_includes output, "Tourniquet"
      assert_empty error
    end
  end

  def test_the_insecure_flag_reaches_an_https_api
    Drar::Fake::TLSServer.run do |server|
      env = {
        "DRAR_API_URL"      => server.api_url,
        "DRAR_ACCESS_TOKEN" => "access-token",
      }

      code, output, error = run_cli(["--insecure", "auth", "me"], env)

      assert_equal 0, code
      assert_includes output, "user_id        1"
      assert_empty error
    end
  end

  def test_an_https_api_is_refused_without_the_insecure_flag
    Drar::Fake::TLSServer.run do |server|
      env = {
        "DRAR_API_URL"      => server.api_url,
        "DRAR_ACCESS_TOKEN" => "access-token",
      }

      code, output, error = run_cli(["auth", "me"], env)

      assert_equal 1, code
      assert_empty output
      assert_match "could not reach", error
    end
  end

  def test_the_help_flag_and_the_help_word_agree
    _code, from_word, _error = run_cli(["help"], no_env)
    _code, from_flag, _error = run_cli(["--help"], no_env)
    _code, from_bare, _error = run_cli([] of String, no_env)

    assert_equal from_word, from_flag
    assert_equal from_word, from_bare
  end

  def test_help_names_a_resource
    code, output, error = run_cli(["help", "requests"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "List and get the requests available to the account"
    assert_includes output, "USAGE\n  drarctl requests <command> [flags]"
    assert_includes output, "  list:"
    assert_includes output, "  get:"
    assert_heading output, "GLOBAL OPTIONS"
    refute_includes output, "INHERITED FLAGS"
    assert_includes output, "LEARN MORE"
    refute_includes output, "Sign in with the OAuth device flow"
  end

  def test_the_resource_help_flag_is_the_resource_help
    _code, from_help, _error = run_cli(["help", "requests"], no_env)
    _code, from_flag, _error = run_cli(["requests", "--help"], no_env)

    assert_equal from_help, from_flag
  end

  def test_the_action_help_names_the_flags_the_command_declares
    code, output, error = run_cli(["requests", "list", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "Usage: drarctl requests list [flags]"
    assert_includes output, "List the requests available to the account"
    refute_includes output, "--page"
    assert_includes output, "--limit=N"
    refute_includes output, "--per-page"
    assert_includes output, "--api-url=URL"
  end

  def test_the_action_help_has_a_command_section_and_a_global_section
    code, output, error = run_cli(["requests", "list", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_heading output, "REQUESTS LIST OPTIONS"
    assert_heading output, "GLOBAL OPTIONS"
    assert flag_line_index(output, "REQUESTS LIST OPTIONS") < flag_line_index(output, "GLOBAL OPTIONS")
  end

  def test_the_action_help_groups_each_flag_under_its_heading
    _code, output, _error = run_cli(["requests", "list", "--help"], no_env)
    command_heading = flag_line_index(output, "REQUESTS LIST OPTIONS")
    global_heading = flag_line_index(output, "GLOBAL OPTIONS")

    command_flags.each do |flag|
      position = flag_line_index(output, flag)

      assert position > command_heading, "#{flag} should come after REQUESTS LIST OPTIONS"
      assert position < global_heading, "#{flag} should come before GLOBAL OPTIONS"
    end

    global_flags.each do |flag|
      assert flag_line_index(output, flag) > global_heading, "#{flag} should come after GLOBAL OPTIONS"
    end
  end

  def test_the_action_help_lists_each_command_flag_once
    _code, output, _error = run_cli(["requests", "list", "--help"], no_env)

    command_flags.each do |flag|
      assert_equal 1, flag_lines(output, flag).size, "#{flag} should be listed exactly once:\n#{output}"
    end

    assert flag_line_index(output, command_flags.last) < flag_line_index(output, "GLOBAL OPTIONS")
  end

  def test_the_action_help_lists_each_global_flag_once
    _code, output, _error = run_cli(["requests", "list", "--help"], no_env)

    global_flags.each do |flag|
      assert_equal 1, flag_lines(output, flag).size, "#{flag} should be listed exactly once:\n#{output}"
    end
  end

  def test_an_action_without_its_own_flags_has_only_the_global_options
    code, output, error = run_cli(["requests", "get", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_heading output, "GLOBAL OPTIONS"
    refute_includes output, "REQUESTS GET OPTIONS"
  end

  def test_the_action_help_keeps_the_command_flags_in_order
    _code, output, _error = run_cli(["requests", "list", "--help"], no_env)
    positions = command_flags.map { |flag| flag_line_index(output, flag) }

    assert_equal positions.sort, positions, "the command flags should keep their order"
  end

  def test_the_action_help_keeps_the_global_flags_in_order
    _code, output, _error = run_cli(["requests", "list", "--help"], no_env)
    positions = global_flags.map { |flag| flag_line_index(output, flag) }

    assert_equal positions.sort, positions, "the global flags should keep their order"
  end

  def test_the_action_help_lines_up_every_option_description
    _code, output, _error = run_cli(["requests", "list", "--help"], no_env)
    columns = (command_flags + global_flags).map { |flag| description_column(output, flag) }

    assert_equal 1, columns.uniq.size, "every option description should start at one column, got #{columns.uniq}"
    assert_equal columns.first, indentation(output, "Products the user has")
  end

  def test_every_help_width_renders
    program_code, program_output, program_error = run_cli(["help"], no_env)
    resource_code, resource_output, resource_error = run_cli(["help", "requests"], no_env)
    action_code, action_output, action_error = run_cli(["requests", "list", "--help"], no_env)

    assert_equal 0, program_code
    assert_empty program_error
    assert_includes program_output, "USAGE"
    assert_includes program_output, "COMMANDS"
    assert_includes program_output, "LEARN MORE"

    assert_equal 0, resource_code
    assert_empty resource_error
    assert_includes resource_output, "USAGE"
    assert_includes resource_output, "COMMANDS"
    assert_includes resource_output, "LEARN MORE"

    assert_equal 0, action_code
    assert_empty action_error
    assert_includes action_output, "Usage: drarctl requests list [flags]"
    assert_includes action_output, "List the requests available to the account"
  end

  def test_the_action_help_has_an_examples_heading
    code, output, error = run_cli(["requests", "list", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_heading output, "EXAMPLES"
  end

  def test_every_example_is_a_copy_pasteable_drarctl_command
    _code, output, _error = run_cli(["requests", "list", "--help"], no_env)
    commands = example_commands(output)

    refute_empty commands, "expected requests list to show examples:\n#{output}"
    commands.each do |command|
      assert command.starts_with?("drarctl "), "an example should start with 'drarctl ':\n#{command.inspect}"
    end
  end

  def test_the_examples_come_after_the_global_options
    _code, output, _error = run_cli(["requests", "list", "--help"], no_env)

    assert flag_line_index(output, "GLOBAL OPTIONS") < flag_line_index(output, "EXAMPLES")
  end

  def test_an_action_without_examples_omits_the_section
    code, output, error = run_cli(["requests", "get", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    refute output.lines.any?(&.starts_with?("EXAMPLES")), "requests get should not show an EXAMPLES section:\n#{output}"
  end

  def test_every_command_example_parses_for_its_command
    commands_with_examples = 0

    Drar::CLI::COMMANDS.each do |command|
      _code, output, _error = run_cli([command.resource, command.action, "--help"], no_env)
      commands = example_commands(output)
      next if commands.empty?

      commands_with_examples += 1
      commands.each do |example|
        argv = Process.parse_arguments(example)

        assert_equal "drarctl", argv.first?, "an example should start with drarctl:\n#{example.inspect}"
        options = Drar::CLI::Options.parse(argv.skip(1), no_env, command)
        assert_equal [command.resource, command.action], options.args.first(2), "an example should name #{command.resource} #{command.action}:\n#{example.inspect}"

        command.validate(options) if command.is_a?(Drar::CLI::ListCommand)

        case command.arity
        in .none?
          assert_empty options.arguments, "an example should pass no arguments:\n#{example.inspect}"
        in .one?
          assert_equal 1, options.arguments.size, "an example should pass one argument:\n#{example.inspect}"
        in .list?
          refute_empty options.arguments, "an example should pass at least one argument:\n#{example.inspect}"
        end
      end
    end

    assert_equal Drar::CLI::COMMANDS.count { |registered| !registered.examples.empty? }, commands_with_examples,
      "every command that declares examples should render them"
    assert commands_with_examples > 0, "expected at least one command to show examples"
  end

  def test_an_action_with_examples_shows_them
    code, output, error = run_cli(["auth", "login", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_heading output, "EXAMPLES"
    refute_empty example_commands(output), "expected auth login to show examples:\n#{output}"
  end

  def test_a_hyphenated_resource_names_its_command_section
    code, output, error = run_cli(["fulfillment-requests", "list", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_heading output, "FULFILLMENT-REQUESTS LIST OPTIONS"
    assert_heading output, "GLOBAL OPTIONS"
  end

  def test_the_action_help_names_the_arguments_the_command_takes
    _code, none, _error = run_cli(["requests", "list", "-h"], no_env)
    _code, one, _error = run_cli(["requests", "get", "-h"], no_env)

    assert_includes none, "Usage: drarctl requests list [flags]"
    assert_includes one, "Usage: drarctl requests get <id> [flags]"
  end

  def test_action_help_never_shows_the_generic_argument_placeholder
    Drar::CLI::COMMANDS.each do |command|
      name = "#{command.resource} #{command.action}"

      code, output, error = run_cli([command.resource, command.action, "--help"], no_env)

      assert_equal 0, code, "#{name} --help should succeed"
      assert_empty error, "#{name} --help should print nothing to stderr"
      usage = output.lines.find(&.starts_with?("Usage: ")) || flunk("#{name} --help should print a Usage line:\n#{output}")

      refute_includes usage, "<argument>", "#{name} should name what its argument is"

      case command.arity
      in .none?
        assert_equal "Usage: drarctl #{name} [flags]", usage
      in .one?
        assert_equal "Usage: drarctl #{name} #{command.usage_arguments} [flags]", usage,
          "#{name} takes one argument, declared as #{command.usage_arguments.inspect}"
      in .list?
        assert usage.starts_with?("Usage: drarctl #{name}"),
          "#{name} should name its resource and action in the usage line, got #{usage.inspect}"
        flunk("a List command (#{name}) now exists: its expected placeholder must be added to this test")
      end
    end

    requests_get = Drar::CLI::COMMANDS.find { |command| command.resource == "requests" && command.action == "get" }
    assert requests_get, "requests get should be registered"
    assert_equal "<id>", requests_get.not_nil!.usage_arguments
  end

  def test_the_action_help_is_reached_before_the_arguments_are_checked
    code, output, error = run_cli(["requests", "get", "1", "2", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "Usage: drarctl requests get <id> [flags]"
  end

  def test_help_reads_out_a_topic
    code, output, error = run_cli(["help", "exit-codes"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "What the codes drarctl exits with mean"
    assert_includes output, "  0    The command did what it said"
    assert_includes output, "  4    The credentials were missing, expired, or the API refused them"
    assert_includes output, "  255  Anything unhandled"
  end

  def test_help_for_an_unknown_resource_or_topic_is_a_usage_error
    code, output, error = run_cli(["help", "nothing"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match "unknown resource or topic", error
  end

  def test_help_takes_a_resource_or_topic_at_most
    code, output, error = run_cli(["help", "requests", "list"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match "help takes a resource or a topic at most", error
  end

  def test_version_prints_the_version_without_credentials
    code, output, error = run_cli(["version"], no_env)

    assert_equal 0, code
    assert_equal "drarctl version #{Drar.version_string}\n", output
    assert_empty error
  end

  def test_version_needs_no_action
    code, output, error = run_cli(["version", "show"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match "version takes no action", error
  end

  def test_the_version_flag_prints_the_version
    code, output, error = run_cli(["--version"], no_env)

    assert_equal 0, code
    assert_equal "drarctl version #{Drar.version_string}\n", output
    assert_empty error
  end

  def test_the_version_flag_beats_a_command
    code, output, error = run_cli(["requests", "list", "--version"], no_env)

    assert_equal 0, code
    assert_equal "drarctl version #{Drar.version_string}\n", output
    assert_empty error
  end

  def test_a_command_that_takes_no_arguments_refuses_one
    code, output, error = run_cli(["requests", "list", "foo"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match "requests list takes no arguments", error
  end

  def test_a_command_that_takes_one_argument_needs_it
    code, output, error = run_cli(["requests", "get"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match "requests get needs one argument", error
  end

  def test_a_command_that_takes_one_argument_refuses_a_second
    code, output, error = run_cli(["requests", "get", "1", "2"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match "requests get takes one argument", error
  end

  def test_the_words_after_a_double_dash_are_arguments
    with_server do |server|
      code, output, error = run_cli(["requests", "get", "--", "2"], api_env(server))

      assert_equal 0, code
      assert_includes output, "Patch"
      assert_empty error
    end
  end

  def test_a_global_flag_before_the_resource_still_names_the_command
    with_server do |server|
      code, output, error = run_cli(["--format=json", "requests", "list"], api_env(server))

      assert_equal 0, code
      assert_equal 2, JSON.parse(output).as_a.size
      assert_empty error
    end
  end

  def test_an_unknown_format_is_a_usage_error_before_anything_is_read
    code, output, error = run_cli(["requests", "list", "--format=yaml"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match "unknown format \"yaml\"", error
    assert_match "text, json, markdown", error
  end

  def test_a_bad_format_is_a_usage_error_before_the_api_is_called
    [
      ["requests", "get", "1", "--format=yaml"],
      ["fulfillment-requests", "create", "--request-id=1", "--reserved=5", "--format=yaml"],
      ["printers", "update", "7", "--status=working", "--format=yaml"],
    ].each do |args|
      with_server do |server|
        code, output, error = run_cli(args, api_env(server))

        assert_equal 2, code, args.join(" ")
        assert_empty output, args.join(" ")
        assert_match /unknown format/, error, args.join(" ")
        assert_match /text, json, markdown/, error, args.join(" ")
        assert_empty server.calls, args.join(" ")
      end
    end
  end

  def test_a_record_the_api_does_not_have_is_a_failure
    with_server do |server|
      code, output, error = run_cli(["requests", "get", "999"], api_env(server))

      assert_equal 1, code
      assert_empty output
      assert_match "unknown record", error
    end
  end

  def test_a_refused_token_exits_four_and_names_the_api
    with_server do |server|
      code, output, error = run_cli(["requests", "list"], api_env(server, "not-the-token"))

      assert_equal 4, code
      assert_empty output
      assert_match "refused the credentials", error
      assert_includes error, server.api_url
      assert_match "drarctl auth login", error
    end
  end

  def test_a_run_without_credentials_exits_four
    with_server do |server|
      code, output, error = run_cli(["requests", "list"], signed_out_env(server))

      assert_equal 4, code
      assert_empty output
      assert_match "not signed in", error
      assert_match "drarctl auth login", error
    end
  end

  def test_the_shell_dispatches_every_line
    output = IO::Memory.new
    error = IO::Memory.new
    input = IO::Memory.new("version\nexit\n")

    code = Drar::CLI.shell(output, error, no_env, Drar::CLI::COMMANDS, input, Drar::Session.new)

    assert_equal 0, code
    assert_equal "drarctl version #{Drar.version_string}\n", output.to_s
    assert_includes error.to_s, "Type 'help' for the commands."
    assert_includes error.to_s, "drarctl> "
  end

  def test_the_shell_reports_a_failed_line_and_keeps_going
    output = IO::Memory.new
    error = IO::Memory.new
    input = IO::Memory.new("nothing list\nversion\nexit\n")

    code = Drar::CLI.shell(output, error, no_env, Drar::CLI::COMMANDS, input, Drar::Session.new)

    assert_equal 0, code
    assert_match "unknown resource", error.to_s
    assert_includes error.to_s, "(exit 2)"
    assert_equal "drarctl version #{Drar.version_string}\n", output.to_s
  end

  private def command_flags : Array(String)
    [
      "--limit=N",
      "--web",
      "--query=TEXT",
      "--search=TEXT",
      "--sort=SORT",
      "--type=TYPE",
      "--scope=SCOPE",
      "--difficulty=LIST",
      "--category=LIST",
      "--filament-type=LIST",
      "--printer-type=LIST",
      "--nozzle-diameter=LIST",
      "--product-color=LIST",
      "--region=LIST",
      "--special [=BOOL]",
      "--special-for-user [=BOOL]",
      "--quality-control [=BOOL]",
      "--quality-check-passed [=BOOL]",
      "--post-processing-enabled [=BOOL]",
      "--min-product-size=MM",
      "--max-product-size=MM",
    ]
  end

  private def global_flags : Array(String)
    [
      "--api-url=URL",
      "--format=FORMAT",
      "--color",
      "--no-color",
      "--verbose",
      "--insecure",
      "-h, --help",
      "--version",
    ]
  end

  # Asserts *heading* is a line of its own, exactly as written.
  private def assert_heading(output : String, heading : String) : Nil
    assert output.lines.includes?(heading), "expected the heading #{heading.inspect} on its own line:\n#{output}"
  end

  # Every line that names *flag*.
  private def flag_lines(output : String, flag : String) : Array(String)
    output.lines.select(&.includes?(flag))
  end

  # The index of *flag*'s one line in the help output.
  private def flag_line_index(output : String, flag : String) : Int32
    lines = flag_lines(output, flag)

    assert_equal 1, lines.size, "expected #{flag.inspect} on exactly one line, found #{lines.size}:\n#{output}"
    output.lines.index(lines.first) || flunk("#{flag.inspect} is missing from the help output:\n#{output}")
  end

  # The column where *flag*'s description starts: after the flag on its line,
  # or the indentation of the next line when the description wrapped.
  private def description_column(output : String, flag : String) : Int32
    lines = output.lines
    index = flag_line_index(output, flag)
    line = lines[index]
    flag_end = (line.index(flag) || flunk("no help line names #{flag.inspect}:\n#{output}")) + flag.size
    rest = line[flag_end..]
    offset = rest.size - rest.lstrip.size

    if offset < rest.size
      flag_end + offset
    else
      continuation = lines[index + 1]? || flunk("no description follows #{flag.inspect}:\n#{output}")
      continuation.size - continuation.lstrip.size
    end
  end

  # How far *text* is indented on its line.
  private def indentation(output : String, text : String) : Int32
    line = output.lines.find(&.includes?(text)) ||
           flunk("no help line contains #{text.inspect}:\n#{output}")
    line.size - line.lstrip.size
  end

  # The lines of the EXAMPLES section: what follows the heading until a blank
  # line or the next heading.
  private def examples_section(output : String) : Array(String)
    lines = output.lines
    heading = lines.index("EXAMPLES")
    return [] of String unless heading

    lines.skip(heading + 1).take_while { |line| !line.empty? && line.starts_with?(" ") }
  end

  # The commands the EXAMPLES section shows, each with its `  $ ` prefix
  # removed. Every line there must be one, so a malformed example fails here.
  private def example_commands(output : String) : Array(String)
    examples_section(output).map do |line|
      assert line.starts_with?("  $ "), "expected an example indented two spaces and starting with '$ ':\n#{line.inspect}"
      command = line.lchop("  $ ")
      refute command.strip.empty?, "an example should not be empty after '$ '"

      command
    end
  end
end
