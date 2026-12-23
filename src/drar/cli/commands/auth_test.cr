require "json"
require "minitest/autorun"

require "../../cli"
require "../test_helper"

# :nodoc:
class CLICommandsAuthTest < Minitest::Test
  include Drar::CLI::TestHelper

  def login_args : Array(String)
    ["auth", "login", "--client-id=#{Drar::Fake::Server::CLIENT_ID}"]
  end

  def test_login_writes_the_code_to_stderr_and_the_account_to_stdout
    with_server do |server|
      code, output, error = run_cli(login_args, signed_out_env(server))

      assert_equal 0, code
      assert_includes output, "user_id"
      assert_includes output, "client_id"
      assert_includes output, Drar::Fake::Server::CLIENT_ID
      assert_includes error, Drar::Fake::Server::USER_CODE
      assert_includes error, "and confirm the code #{Drar::Fake::Server::USER_CODE}."
      assert_includes error, "Waiting for approval..."
      assert_includes error, "https://app.drukarmy.org.ua/profile/devices?user_code=#{Drar::Fake::Server::USER_CODE}"
    end
  end

  def test_login_prints_https_links_for_a_schemeless_verification_uri
    with_server do |server|
      server.schemeless_verification_uri = true

      code, _output, error = run_cli(login_args, signed_out_env(server))

      assert_equal 0, code
      assert_includes error, "Open https://app.drukarmy.org.ua/profile/devices"
      assert_includes error, "Or open https://app.drukarmy.org.ua/profile/devices?user_code=#{Drar::Fake::Server::USER_CODE}"
    end
  end

  def test_login_stores_the_tokens_on_the_session
    with_server do |server|
      session = Drar::Session.new

      code, _output, _error = run_cli(login_args, signed_out_env(server), session: session)

      assert_equal 0, code
      assert_equal server.access_token, session.access_token
      assert_equal server.refresh_token, session.refresh_token
      assert_equal Drar::Fake::Server::CLIENT_ID, session.client_id
      assert session.refreshable?
    end
  end

  def test_login_asks_the_api_for_a_device_and_a_token
    with_server do |server|
      run_cli(login_args, signed_out_env(server))

      paths = server.calls.map(&.path)
      assert_includes paths, Drar::Client::DEVICE_CODE_PATH
      assert_includes paths, Drar::Client::TOKEN_PATH
      assert_includes paths, Drar::Client::ME_PATH
    end
  end

  def test_login_in_json_is_one_object
    with_server do |server|
      code, output, _error = run_cli(login_args + ["--format=json"], signed_out_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_equal "1", parsed["user_id"].as_s
      assert_equal Drar::Fake::Server::CLIENT_ID, parsed["client_id"].as_s
      assert_equal "user read:requests", parsed["scope"].as_s
    end
  end

  def test_login_verbose_prints_redacted_traces
    with_server do |server|
      code, output, error = run_cli(login_args + ["--verbose"], signed_out_env(server))

      assert_equal 0, code
      assert_includes output, "user_id"
      assert_includes error, "Request method=POST "
      assert_includes error, "#{server.api_url}#{Drar::Client::DEVICE_CODE_PATH}"
      assert_includes error, "#{server.api_url}#{Drar::Client::TOKEN_PATH}"
      assert_includes error, "#{server.api_url}#{Drar::Client::ME_PATH}"
      assert_includes error, "Response status=200 OK"
      assert_includes error, %("User-Agent" => "#{Drar.user_agent}")
      assert_includes error, %("Authorization" => "Bearer [REDACTED]")
      authorization = error.lines.find(&.includes?("Authorization"))
      refute_nil authorization
      refute_includes authorization.not_nil!, server.access_token
      refute_includes error, server.access_token
      refute_includes error, server.refresh_token
      refute_includes error, Drar::Fake::Server::DEVICE_CODE
      assert_equal 3, error.lines.count(&.includes?("Request method="))
      assert_equal 3, error.lines.count(&.includes?("Response status="))
      refute_includes error, "TRACE - > "
      refute_includes error, "TRACE - < "
    end
  end

  def test_login_reads_the_client_id_from_the_environment
    with_server do |server|
      env = signed_out_env(server).merge({"DRAR_CLIENT_ID" => Drar::Fake::Server::CLIENT_ID})

      code, output, error = run_cli(["auth", "login"], env)

      assert_equal 0, code
      assert_includes output, Drar::Fake::Server::CLIENT_ID
      assert_includes error, "Waiting for approval..."
    end
  end

  def test_login_asks_for_the_scope_it_was_given
    with_server do |server|
      scope = "user read:requests read:reports"

      code, _output, _error = run_cli(
        login_args + ["--scope=#{scope}"],
        signed_out_env(server),
      )

      assert_equal 0, code
      device_call = server.calls.find { |call| call.path == Drar::Client::DEVICE_CODE_PATH }.not_nil!
      assert_equal scope, device_call.form["scope"]
    end
  end

  def test_login_asks_for_the_scope_from_the_environment
    with_server do |server|
      scope = "user read:requests read:reports"

      code, _output, _error = run_cli(login_args, signed_out_env(server).merge({"DRAR_SCOPE" => scope}))

      assert_equal 0, code
      device_call = server.calls.find { |call| call.path == Drar::Client::DEVICE_CODE_PATH }.not_nil!
      assert_equal scope, device_call.form["scope"]
    end
  end

  def test_login_asks_for_the_default_scope_by_default
    with_server do |server|
      code, _output, _error = run_cli(login_args, signed_out_env(server))

      assert_equal 0, code
      device_call = server.calls.find { |call| call.path == Drar::Client::DEVICE_CODE_PATH }.not_nil!
      assert_equal Drar::DEFAULT_SCOPE, device_call.form["scope"]
    end
  end

  def test_login_polls_again_after_the_api_says_pending
    with_server do |server|
      server.pending_polls = 1

      code, output, error = run_cli(login_args, signed_out_env(server))

      assert_equal 0, code
      assert_includes output, "user_id"
      assert_includes error, "Waiting for approval..."
      assert_equal 0, server.pending_polls
      assert_equal 2, server.calls.count { |call| call.path == Drar::Client::TOKEN_PATH }
    end
  end

  def test_login_without_a_client_id_and_without_a_terminal_is_a_usage_error
    with_server do |server|
      code, output, error = run_cli(["auth", "login"], signed_out_env(server))

      assert_equal 2, code
      assert_empty output
      assert_match "--client-id is required", error
      assert_match "DRAR_CLIENT_ID", error
      assert_empty server.calls
    end
  end

  def test_login_reports_a_denied_sign_in
    with_server do |server|
      server.deny = true

      code, output, error = run_cli(login_args, signed_out_env(server))

      assert_equal 1, code
      assert_empty output
      assert_match "the sign-in was denied", error
    end
  end

  def test_login_reports_an_expired_code
    with_server do |server|
      server.expired = true

      code, output, error = run_cli(login_args, signed_out_env(server))

      assert_equal 1, code
      assert_empty output
      assert_match "the code expired", error
      assert_match "drarctl auth login", error
    end
  end

  def test_login_reports_an_invalid_scope_from_the_token_endpoint
    with_server do |server|
      server.token_failure = HTTP::Status::BAD_REQUEST
      server.token_failure_body = %({"success":false,"error":{"code":"invalid_scope","message":"Invalid scope value in the request"}})

      code, output, error = run_cli(login_args, signed_out_env(server))

      assert_equal 1, code
      assert_empty output
      assert_includes error, "Invalid scope value in the request"
      assert_includes error, Drar::DEFAULT_SCOPE
      refute_includes error, "the sign-in was denied"
      assert_equal 2, server.calls.size
      assert_equal Drar::Client::DEVICE_CODE_PATH, server.calls.first.path
      assert_equal Drar::Client::TOKEN_PATH, server.calls.last.path
      refute_includes server.calls.map(&.path), Drar::Client::ME_PATH
    end
  end

  def test_login_reports_a_custom_scope_rejected_with_invalid_scope
    with_server do |server|
      scope = "user read:requests"
      server.token_failure = HTTP::Status::BAD_REQUEST
      server.token_failure_body = %({"success":false,"error":{"code":"invalid_scope","message":"Invalid scope value in the request"}})

      code, output, error = run_cli(login_args + ["--scope=#{scope}"], signed_out_env(server))

      assert_equal 1, code
      assert_empty output
      assert_includes error, scope
      refute_includes error, "read:printers"
      device_call = server.calls.find { |call| call.path == Drar::Client::DEVICE_CODE_PATH }.not_nil!
      assert_equal scope, device_call.form["scope"]
    end
  end

  def test_login_reports_an_invalid_scope_from_a_flat_oauth_error
    with_server do |server|
      server.token_failure = HTTP::Status::BAD_REQUEST
      server.token_failure_body = %({"error":"invalid_scope","error_description":"Invalid scope value in the request"})

      code, output, error = run_cli(login_args, signed_out_env(server))

      assert_equal 1, code
      assert_empty output
      assert_includes error, "Invalid scope value in the request"
      assert_includes error, Drar::DEFAULT_SCOPE
      refute_includes error, "the sign-in was denied"
      assert_equal 2, server.calls.size
      assert_equal Drar::Client::DEVICE_CODE_PATH, server.calls.first.path
      assert_equal Drar::Client::TOKEN_PATH, server.calls.last.path
      refute_includes server.calls.map(&.path), Drar::Client::ME_PATH
    end
  end

  def test_me_shows_the_signed_in_account
    with_server do |server|
      code, output, error = run_cli(["auth", "me"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "user_id        1"
      assert_includes output, "connection_id  2"
      assert_includes output, "client_id      #{Drar::Fake::Server::CLIENT_ID}"
      assert_includes output, "scope          user read:requests"
      assert_includes output, "expires_at     2026-11-30T23:00:00Z"
      assert_equal Drar::Client::ME_PATH, server.calls.last.path
    end
  end

  def test_me_in_json_is_one_object
    with_server do |server|
      code, output, _error = run_cli(["auth", "me", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_equal "1", parsed["user_id"].as_s
      assert_equal Drar::Fake::Server::CLIENT_ID, parsed["client_id"].as_s
    end
  end

  def test_me_without_a_token_is_a_missing_credential
    with_server do |server|
      code, output, error = run_cli(["auth", "me"], signed_out_env(server))

      assert_equal 4, code
      assert_empty output
      assert_match "not signed in", error
      assert_match "drarctl auth login", error
      assert_empty server.calls
    end
  end

  def test_me_with_a_refused_token_exits_four_and_names_the_api
    with_server do |server|
      code, output, error = run_cli(["auth", "me"], api_env(server, "not-the-token"))

      assert_equal 4, code
      assert_empty output
      assert_match "refused the credentials", error
      assert_includes error, server.api_url
    end
  end

  def test_logout_prints_signed_out_and_forgets_the_tokens
    with_server do |server|
      session = Drar::Session.new(
        access_token: server.access_token,
        refresh_token: server.refresh_token,
        client_id: Drar::Fake::Server::CLIENT_ID,
      )

      code, output, error = run_cli(["auth", "logout"], signed_out_env(server), session: session)

      assert_equal 0, code
      assert_equal "Signed out.\n", output
      assert_empty error
      assert_nil session.access_token
      assert_nil session.refresh_token
      assert_nil session.client_id
    end
  end

  def test_logout_revokes_the_refresh_token
    with_server do |server|
      session = Drar::Session.new(
        access_token: server.access_token,
        refresh_token: server.refresh_token,
      )

      run_cli(["auth", "logout"], signed_out_env(server), session: session)

      revokes = server.calls.select { |call| call.path == Drar::Client::REVOKE_PATH }
      assert_equal 1, revokes.size
      assert_equal server.refresh_token, revokes.first.form["token"]
    end
  end

  def test_logout_without_a_token_still_signs_out
    with_server do |server|
      code, output, error = run_cli(["auth", "logout"], signed_out_env(server))

      assert_equal 0, code
      assert_equal "Signed out.\n", output
      assert_empty error
      assert_empty server.calls
    end
  end
end
