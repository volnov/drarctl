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
      {"fulfillment-reports", "list"},
      {"fulfillment-reports", "get"},
    }.each do |pair|
      assert_includes names, pair.join(" ")
    end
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
    assert_includes output, "GENERAL OPTIONS"
    assert_includes output, "LEARN MORE"
  end

  def test_the_program_help_lists_the_general_options
    _code, output, _error = run_cli(["--help"], no_env)

    assert_includes output, "--api-url=URL"
    assert_includes output, "DRAR_API_URL"
    assert_includes output, "--client-id=UUID"
    assert_includes output, "DRAR_CLIENT_ID"
    assert_includes output, "--scope=SCOPES"
    assert_includes output, "DRAR_SCOPE"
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
    assert_includes output, "INHERITED FLAGS"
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
    assert_includes output, "--page=N"
    assert_includes output, "--per-page=N"
    assert_includes output, "--api-url=URL"
  end

  def test_the_action_help_says_how_many_arguments_the_command_takes
    _code, none, _error = run_cli(["requests", "list", "-h"], no_env)
    _code, one, _error = run_cli(["requests", "get", "-h"], no_env)

    assert_includes none, "Usage: drarctl requests list [flags]"
    assert_includes one, "Usage: drarctl requests get <argument> [flags]"
  end

  def test_the_action_help_is_reached_before_the_arguments_are_checked
    code, output, error = run_cli(["requests", "get", "1", "2", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "Usage: drarctl requests get <argument> [flags]"
  end

  def test_help_reads_out_a_topic
    code, output, error = run_cli(["help", "exit-codes"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "What the codes drarctl exits with mean"
    assert_includes output, "  0    The command did what it said"
    assert_includes output, "  4    The credentials were missing, or the API refused them"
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

  def test_a_record_the_api_does_not_have_is_a_failure
    with_server do |server|
      code, output, error = run_cli(["requests", "get", "999"], api_env(server))

      assert_equal 1, code
      assert_empty output
      assert_match "404 Not Found", error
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
end
