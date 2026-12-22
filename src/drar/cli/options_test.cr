require "minitest/autorun"

require "../cli"

# :nodoc:
class CLIOptionsTest < Minitest::Test
  def options(
    args : Array(String),
    env : Hash(String, String) = Hash(String, String).new,
    command : Drar::CLI::Command? = nil,
    session : Drar::Session? = nil,
  ) : Drar::CLI::Options
    Drar::CLI::Options.parse(args, env, command, session)
  end

  def test_the_api_url_is_the_public_one_by_default
    assert_equal Drar::DEFAULT_API_URL, options(["requests", "list"]).api_url
  end

  def test_the_environment_names_the_api_url
    chosen = options(["requests", "list"], {"DRAR_API_URL" => "http://example.test:8080"})

    assert_equal "http://example.test:8080", chosen.api_url
  end

  def test_the_api_url_flag_beats_the_environment
    chosen = options(
      ["requests", "list", "--api-url=http://flag.test"],
      {"DRAR_API_URL" => "http://env.test"},
    )

    assert_equal "http://flag.test", chosen.api_url
  end

  def test_a_blank_api_url_falls_back_to_the_default
    assert_equal Drar::DEFAULT_API_URL, options(["requests", "list", "--api-url="]).api_url
    assert_equal Drar::DEFAULT_API_URL, options(["requests", "list"], {"DRAR_API_URL" => ""}).api_url
  end

  def test_the_client_id_is_missing_by_default
    assert_nil options(["auth", "login"]).client_id
    assert_nil options(["auth", "login"], {"DRAR_CLIENT_ID" => ""}).client_id
  end

  def test_the_environment_names_the_client_id
    chosen = options(["auth", "login"], {"DRAR_CLIENT_ID" => "env-client"})

    assert_equal "env-client", chosen.client_id
  end

  def test_the_client_id_flag_is_read_for_auth_login
    chosen = options(
      ["auth", "login", "--client-id=flag-client"],
      Hash(String, String).new,
      Drar::CLI::AuthLogin.new,
    )

    assert_equal "flag-client", chosen.client_id
  end

  def test_the_client_id_flag_beats_the_environment
    chosen = options(
      ["auth", "login", "--client-id=flag-client"],
      {"DRAR_CLIENT_ID" => "env-client"},
      Drar::CLI::AuthLogin.new,
    )

    assert_equal "flag-client", chosen.client_id
  end

  def test_a_blank_client_id_flag_clears_the_environment_one
    chosen = options(
      ["auth", "login", "--client-id="],
      {"DRAR_CLIENT_ID" => "env-client"},
      Drar::CLI::AuthLogin.new,
    )

    assert_nil chosen.client_id
  end

  def test_the_client_id_flag_is_unknown_to_another_command
    error = assert_raises(Drar::CLI::UsageError) do
      options(
        ["requests", "list", "--client-id=flag-client"],
        Hash(String, String).new,
        Drar::CLI::RequestsList.new,
      )
    end

    assert_match "unknown flag --client-id", error.message.to_s
  end

  def test_the_client_id_flag_is_unknown_without_a_command
    error = assert_raises(Drar::CLI::UsageError) do
      options(["auth", "login", "--client-id=flag-client"])
    end

    assert_match "unknown flag --client-id", error.message.to_s
  end

  def test_the_scope_is_the_default_one_by_default
    assert_equal Drar::DEFAULT_SCOPE, options(["auth", "login"]).scope
  end

  def test_the_environment_names_the_scope
    chosen = options(["auth", "login"], {"DRAR_SCOPE" => "user read:reports"})

    assert_equal "user read:reports", chosen.scope
  end

  def test_the_scope_flag_is_read_for_auth_login
    chosen = options(
      ["auth", "login", "--scope=flag:scope"],
      Hash(String, String).new,
      Drar::CLI::AuthLogin.new,
    )

    assert_equal "flag:scope", chosen.scope
  end

  def test_the_scope_flag_beats_the_environment
    chosen = options(
      ["auth", "login", "--scope=flag:scope"],
      {"DRAR_SCOPE" => "user read:reports"},
      Drar::CLI::AuthLogin.new,
    )

    assert_equal "flag:scope", chosen.scope
  end

  def test_a_blank_scope_falls_back_to_the_default
    assert_equal Drar::DEFAULT_SCOPE, options(
      ["auth", "login", "--scope="],
      Hash(String, String).new,
      Drar::CLI::AuthLogin.new,
    ).scope
    assert_equal Drar::DEFAULT_SCOPE, options(
      ["auth", "login"],
      {"DRAR_SCOPE" => ""},
      Drar::CLI::AuthLogin.new,
    ).scope
  end

  def test_the_scope_flag_is_unknown_to_another_command
    error = assert_raises(Drar::CLI::UsageError) do
      options(
        ["fulfillment-requests", "list", "--scope=flag:scope"],
        Hash(String, String).new,
        Drar::CLI::FulfillmentRequestsList.new,
      )
    end

    assert_match "unknown flag --scope", error.message.to_s
  end

  def test_the_per_page_flag_is_unknown_to_a_list_command
    error = assert_raises(Drar::CLI::UsageError) do
      options(
        ["requests", "list", "--per-page=5"],
        Hash(String, String).new,
        Drar::CLI::RequestsList.new,
      )
    end

    assert_match "unknown flag --per-page", error.message.to_s
  end

  def test_the_scope_flag_is_unknown_without_a_command
    error = assert_raises(Drar::CLI::UsageError) do
      options(["auth", "login", "--scope=flag:scope"])
    end

    assert_match "unknown flag --scope", error.message.to_s
  end

  def test_the_format_is_text_by_default
    assert_equal "text", options(["requests", "list"]).format
    assert_equal "text", options(["requests", "list"], {"DRAR_FORMAT" => ""}).format
  end

  def test_the_environment_names_the_format
    assert_equal "markdown", options(["requests", "list"], {"DRAR_FORMAT" => "markdown"}).format
  end

  def test_the_format_flag_beats_the_environment
    chosen = options(["requests", "list", "--format=json"], {"DRAR_FORMAT" => "markdown"})

    assert_equal "json", chosen.format
  end

  def test_a_blank_format_flag_is_kept_so_it_can_be_refused
    chosen = options(["requests", "list", "--format="])

    assert_equal "", chosen.format
    assert_raises(Drar::CLI::UsageError) { chosen.formatter }
  end

  def test_the_format_resolves_to_the_formatter_that_writes_it
    assert options(["requests", "list", "--format=markdown"]).formatter.is_a?(Drar::CLI::MarkdownFormatter)
    assert options(["requests", "list", "--format=json"]).formatter.is_a?(Drar::CLI::JSONFormatter)
    assert options(["requests", "list"]).formatter.is_a?(Drar::CLI::TextFormatter)
  end

  def test_an_unknown_format_is_refused_where_it_is_used
    chosen = options(["requests", "list"], {"DRAR_FORMAT" => "yaml"})

    assert_equal "yaml", chosen.format
    error = assert_raises(Drar::CLI::UsageError) { chosen.formatter }

    assert_match "yaml", error.message.to_s
    assert_match "text, json, markdown", error.message.to_s
  end

  def test_the_args_are_the_words_that_are_not_flags
    chosen = options(["requests", "list", "--format=json"], Hash(String, String).new, Drar::CLI::RequestsList.new)

    assert_equal ["requests", "list"], chosen.args
    assert_empty chosen.arguments
  end

  def test_the_arguments_are_what_follows_the_resource_and_action
    chosen = options(["requests", "get", "42"], Hash(String, String).new, Drar::CLI::RequestsGet.new)

    assert_equal ["requests", "get", "42"], chosen.args
    assert_equal ["42"], chosen.arguments
  end

  def test_a_double_dash_keeps_an_argument_that_looks_like_a_flag
    chosen = options(["requests", "get", "--", "--42"], Hash(String, String).new, Drar::CLI::RequestsGet.new)

    assert_equal ["requests", "get", "--42"], chosen.args
    assert_equal ["--42"], chosen.arguments
  end

  def test_a_commands_own_flag_reaches_its_flags
    chosen = options(
      ["requests", "list", "--query=Tourniquet", "--limit=5"],
      Hash(String, String).new,
      Drar::CLI::RequestsList.new,
    )

    assert_equal "Tourniquet", chosen.flags["query"]
    assert_equal "5", chosen.flags["limit"]
  end

  def test_a_flag_that_was_not_passed_is_missing
    chosen = options(["requests", "list"], Hash(String, String).new, Drar::CLI::RequestsList.new)

    assert_nil chosen.flags["query"]
    assert_nil chosen.flags["limit"]
  end

  def test_verbose_is_off_unless_it_is_asked_for
    refute options(["requests", "list"]).verbose?
    assert options(["requests", "list", "--verbose"]).verbose?
  end

  def test_insecure_is_off_unless_it_is_asked_for
    refute options(["requests", "list"]).insecure?
    assert options(["requests", "list", "--insecure"]).insecure?
  end

  def test_insecure_is_a_global_flag_wherever_it_appears
    assert options(["--insecure", "requests", "list"]).insecure?
    assert options(["requests", "--insecure", "list"]).insecure?
    assert options(["requests", "list", "--insecure"]).insecure?
    assert options(["requests", "get", "42", "--insecure"]).insecure?
  end

  def test_help_is_off_unless_it_is_asked_for
    refute options(["requests", "list"]).help?
    assert options(["requests", "list", "-h"]).help?
    assert options(["requests", "list", "--help"]).help?
  end

  def test_version_is_off_unless_it_is_asked_for
    refute options(["requests", "list"]).version?
    assert options(["requests", "list", "--version"]).version?
  end

  def test_a_missing_flag_value_is_a_usage_error
    error = assert_raises(Drar::CLI::UsageError) { options(["requests", "list", "--format"]) }

    assert_match "--format needs a value", error.message.to_s
  end

  def test_an_unknown_flag_is_a_usage_error
    error = assert_raises(Drar::CLI::UsageError) { options(["requests", "list", "--colour"]) }

    assert_match "unknown flag --colour", error.message.to_s
  end

  def test_a_command_flag_before_the_resource_is_unknown
    error = assert_raises(Drar::CLI::UsageError) { options(["--query=x", "requests", "list"]) }

    assert_match "--query", error.message.to_s
  end

  def test_the_client_is_built_for_the_api_url_and_the_session
    session = Drar::Session.new(access_token: "access-42")
    chosen = options(["requests", "list", "--api-url=http://example.test:8080"], Hash(String, String).new, nil, session)

    assert_equal "http://example.test:8080", chosen.client.api_url
    assert_same session, chosen.client.session
  end

  def test_the_session_is_the_one_the_run_was_given
    session = Drar::Session.new
    chosen = Drar::CLI::Options.parse(["requests", "list"], Hash(String, String).new, nil, session)

    assert_same session, chosen.session
  end

  def test_a_run_without_a_session_reads_one_from_the_environment
    chosen = Drar::CLI::Options.parse(
      ["requests", "list"],
      {"DRAR_ACCESS_TOKEN" => "env-token"},
    )

    assert_equal "env-token", chosen.session.access_token
  end

  def test_positional_drops_the_global_flags
    words = Drar::CLI::Options.positional(["--format=json", "requests", "list"])

    assert_equal ["requests", "list"], words
  end

  def test_positional_keeps_what_follows_a_double_dash
    words = Drar::CLI::Options.positional(["requests", "get", "--", "42"])

    assert_equal ["requests", "get", "42"], words
  end

  def test_positional_names_the_resource_and_action_even_with_a_commands_flag
    words = Drar::CLI::Options.positional(["requests", "list", "--limit=5"])

    assert_equal "requests", words[0]?
    assert_equal "list", words[1]?
  end
end
