require "json"
require "minitest/autorun"

require "../cli"
require "./test_helper"

# :nodoc:
class CLIInfoTest < Minitest::Test
  include Drar::CLI::TestHelper

  def no_env : Hash(String, String)
    Hash(String, String).new
  end

  def test_info_prints_the_current_session_as_a_key_value_table
    code, output, error = run_cli(["info"], {"DRAR_ACCESS_TOKEN" => "access-123"})

    assert_equal 0, code
    assert_empty error
    assert_includes output, "signed_in      yes"
    assert_includes output, "api_url        #{Drar::DEFAULT_API_URL}"
    assert_includes output, "client_id      \n"
    assert_includes output, "access_token   access-123"
    assert_includes output, "refresh_token  \n"
    assert_includes output, "expires_at     \n"
    assert_includes output, "expired        no"
  end

  def test_info_reads_only_the_session_and_makes_no_request
    env = {
      "DRAR_ACCESS_TOKEN" => "access-123",
      "DRAR_API_URL"      => "http://127.0.0.1:1",
    }

    code, output, error = run_cli(["info"], env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "signed_in      yes"
    assert_includes output, "api_url        http://127.0.0.1:1"
    assert_includes output, "access_token   access-123"
  end

  def test_info_names_the_api_url_flag
    code, output, _error = run_cli(
      ["info", "--api-url=http://example.test"],
      {"DRAR_ACCESS_TOKEN" => "access-123"},
    )

    assert_equal 0, code
    assert_includes output, "api_url        http://example.test"
    assert_includes output, "signed_in      yes"
  end

  def test_info_prints_both_tokens_and_whether_they_expired
    session = Drar::Session.new(
      access_token: "a",
      refresh_token: "r",
      expires_at: Time.utc,
      client_id: "c",
    )

    code, output, error = run_cli(["info"], no_env, session: session)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "signed_in      yes"
    assert_includes output, "client_id      c"
    assert_includes output, "access_token   a"
    assert_includes output, "refresh_token  r"
    assert_includes output, "expires_at     #{session.expires_at.not_nil!}"
    assert_includes output, "expired        yes"
  end

  def test_info_signed_out_prints_no_tokens
    code, output, error = run_cli(["info"], no_env)

    expected = [
      "signed_in      no",
      "api_url        #{Drar::DEFAULT_API_URL}",
      "client_id      ",
      "access_token   ",
      "refresh_token  ",
      "expires_at     ",
      "expired        no",
    ].join("\n")

    assert_equal 0, code
    assert_empty error
    assert_equal "#{expected}\n", output
  end

  def test_info_in_json_exposes_the_same_keys
    code, output, error = run_cli(
      ["info", "--format=json"],
      {"DRAR_ACCESS_TOKEN" => "access-123"},
    )
    parsed = JSON.parse(output)

    assert_equal 0, code
    assert_empty error
    assert_equal "yes", parsed["signed_in"].as_s
    assert_equal Drar::DEFAULT_API_URL, parsed["api_url"].as_s
    assert_nil parsed["client_id"].as_s?
    assert_equal "access-123", parsed["access_token"].as_s
    assert_nil parsed["refresh_token"].as_s?
    assert_nil parsed["expires_at"].as_s?
    assert_equal "no", parsed["expired"].as_s
  end

  def test_info_help_is_the_info_help
    code, output, error = run_cli(["info", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "Usage: drarctl info"
    assert_includes output, "Show the current session's API URL, tokens and expiry."
    assert_includes output, "Tokens are printed in full."
  end

  def test_help_info_is_the_info_help
    _code, from_help, _error = run_cli(["help", "info"], no_env)
    _code, from_flag, _error = run_cli(["info", "--help"], no_env)

    assert_equal from_flag, from_help
    assert_includes from_help, "Usage: drarctl info"
  end

  def test_info_takes_no_action
    code, output, error = run_cli(["info", "show"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match "info takes no action", error
  end

  def test_the_program_help_lists_info_under_other_commands
    code, output, error = run_cli(["help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "OTHER COMMANDS"
    assert_includes output, "  info:"
    assert_includes output, "Show the current session's API URL, tokens and expiry"
  end

  def test_a_shell_line_runs_info
    session = Drar::Session.new(access_token: "shell-token")
    output = IO::Memory.new
    error = IO::Memory.new

    code = Drar::CLI.shell(
      output,
      error,
      no_env,
      Drar::CLI::COMMANDS,
      IO::Memory.new("info\nexit\n"),
      session,
    )

    assert_equal 0, code
    assert_includes output.to_s, "signed_in      yes"
    assert_includes output.to_s, "access_token   shell-token"
    assert_includes error.to_s, "drarctl> "
  end
end
