require "file_utils"
require "json"
require "minitest/autorun"
require "random/secure"

require "../../cli"
require "../test_helper"

# :nodoc:
class CLICommandsAuthStatusTest < Minitest::Test
  include Drar::CLI::TestHelper

  private def no_env : Hash(String, String)
    Hash(String, String).new
  end

  # The environment that points a run at *server* without a token in it, so an
  # explicit session is the one that signs in.
  private def server_env(server : Drar::Fake::Server) : Hash(String, String)
    {"DRAR_API_URL" => server.api_url, "DRAR_CACHE_DIR" => cache_dir(server)}
  end

  # A session opened the way the binary opens it: the file the environment
  # names, read on first use.
  private def stored_session(env : Hash(String, String)) : Drar::Session
    Drar::Session.open(env, IO::Memory.new, IO::Memory.new)
  end

  # A directory of its own per case, so no test reads or writes the real
  # session file.
  private def with_session_directory(&)
    directory = File.join(Dir.tempdir, "drarctl-auth-status-test-#{Process.pid}-#{Random::Secure.hex(8)}")
    Dir.mkdir_p(directory)

    begin
      yield directory
    ensure
      FileUtils.rm_rf(directory)
    end
  end

  # Writes a plain session file, the shape `auth login` leaves behind.
  private def store_session(
    path : String,
    access_token : String,
    refresh_token : String? = nil,
    expires_at : Time? = nil,
  ) : Nil
    Drar::SessionFile.new(path).write(JSON.build do |json|
      json.object do
        json.field "access_token", access_token
        json.field "refresh_token", refresh_token
        json.field "expires_at", expires_at.try(&.to_utc.to_rfc3339)
        json.field "client_id", Drar::Fake::Server::CLIENT_ID
      end
    end)
  end

  # Asserts *masked* keeps the ends of *token* with stars between, and is not
  # the token itself.
  private def assert_masked(masked : String, token : String) : Nil
    refute_equal token, masked
    assert_includes masked, "*"
    assert masked.starts_with?(token[0]), "#{masked.inspect} does not start with #{token[0]}"
    assert masked.ends_with?(token[-1]), "#{masked.inspect} does not end with #{token[-1]}"
  end

  # The masked token the text report shows.
  private def token_line(output : String) : String
    line = output.lines.find(&.includes?("- Token:"))
    refute_nil line

    line.not_nil!.split("- Token:", 2).last.strip
  end

  def test_status_prints_the_host_and_the_account_details
    with_server do |server|
      code, output, error = run_cli(["auth", "status"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "127.0.0.1", output.lines.first?
      assert_includes output, "✓ Logged in to 127.0.0.1 account 1 (none)"
      assert_includes output, "- Active account: true"
      assert_includes output, "- Token scopes: 'user', 'read:requests'"
      assert_includes output, "- Expires at: 2026-11-30T23:00:00Z"
      refute_includes output, "\e["
      assert_equal ["/api/oauth/me"], server.calls.map(&.path)
    end
  end

  def test_status_masks_the_access_token
    with_server do |server|
      code, output, error = run_cli(["auth", "status"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_masked token_line(output), server.access_token
      refute_includes output, server.access_token
      refute_includes error, server.access_token
    end
  end

  def test_status_shows_the_session_file_path
    with_session_directory do |directory|
      with_server do |server|
        path = File.join(directory, "session.json")
        store_session(path, server.access_token)
        env = server_env(server).merge({"DRAR_SESSION_FILE" => path})

        code, output, error = run_cli(["auth", "status"], env, session: stored_session(env))

        assert_equal 0, code
        assert_empty error
        assert_includes output, "account 1 (#{path})"
        assert_equal ["/api/oauth/me"], server.calls.map(&.path)
      end
    end
  end

  def test_status_prefers_the_expiry_the_api_reports
    with_server do |server|
      session = Drar::Session.new(
        access_token: server.access_token,
        expires_at: Time.utc(2030, 1, 2, 3, 4, 5),
      )

      code, output, _error = run_cli(["auth", "status"], server_env(server), session: session)

      assert_equal 0, code
      assert_includes output, "- Expires at: 2026-11-30T23:00:00Z"
      refute_includes output, "2030"
    end
  end

  def test_status_falls_back_to_the_session_expiry
    with_server do |server|
      server.path_failures["/api/oauth/me"] = {HTTP::Status::OK, %({"user_id": 1})}
      session = Drar::Session.new(
        access_token: server.access_token,
        expires_at: Time.utc(2030, 1, 2, 3, 4, 5),
      )

      code, output, _error = run_cli(["auth", "status"], server_env(server), session: session)

      assert_equal 0, code
      assert_includes output, "2030-01-02"
    end
  end

  def test_status_omits_the_expiry_when_neither_is_known
    with_server do |server|
      server.path_failures["/api/oauth/me"] = {HTTP::Status::OK, %({"user_id": 1})}
      session = Drar::Session.new(access_token: server.access_token)

      code, output, _error = run_cli(["auth", "status"], server_env(server), session: session)

      assert_equal 0, code
      refute_includes output, "Expires at"
    end
  end

  def test_status_without_a_token_is_not_logged_in
    with_server do |server|
      code, output, _error = run_cli(["auth", "status"], signed_out_env(server))

      assert_equal 4, code
      assert_includes output, "Not logged in"
      assert_includes output, "(none)"
      assert_includes output, "drarctl auth login"
      assert_empty server.calls
    end
  end

  def test_status_without_a_token_shows_the_session_file_path
    with_session_directory do |directory|
      with_server do |server|
        path = File.join(directory, "session.json")
        env = server_env(server).merge({"DRAR_SESSION_FILE" => path})
        session = Drar::Session.new(file: Drar::SessionFile.new(path))

        code, output, _error = run_cli(["auth", "status"], env, session: session)

        assert_equal 4, code
        assert_includes output, "Not logged in"
        assert_includes output, path
        assert_includes output, "drarctl auth login"
        assert_empty server.calls
      end
    end
  end

  def test_status_with_an_expired_token_and_no_refresh_token_is_expired_without_a_call
    with_session_directory do |directory|
      with_server do |server|
        path = File.join(directory, "session.json")
        store_session(path, "expired-access-token", expires_at: Time.utc(2020, 1, 1))
        env = server_env(server).merge({"DRAR_SESSION_FILE" => path})
        session = stored_session(env)

        code, output, _error = run_cli(["auth", "status"], env, session: session)

        assert_equal 4, code
        assert_match /expired/i, output
        refute_match /invalid/i, output
        assert_empty server.calls
      end
    end
  end

  def test_status_with_an_expired_token_and_a_refresh_token_refreshes_then_verifies
    with_session_directory do |directory|
      with_server do |server|
        path = File.join(directory, "session.json")
        store_session(
          path,
          "expired-access-token",
          refresh_token: server.refresh_token,
          expires_at: Time.utc(2020, 1, 1),
        )
        env = server_env(server).merge({"DRAR_SESSION_FILE" => path})
        session = stored_session(env)

        code, output, error = run_cli(["auth", "status"], env, session: session)

        assert_equal 0, code
        assert_empty error
        assert_includes output, "Logged in"
        paths = server.calls.map(&.path)
        assert_equal 1, paths.count(Drar::Client::TOKEN_PATH)
        assert_equal 1, paths.count(Drar::Client::ME_PATH)
        assert paths.index(Drar::Client::TOKEN_PATH).not_nil! < paths.index(Drar::Client::ME_PATH).not_nil!

        saved = JSON.parse(File.read(path))
        assert_equal server.access_token, saved["access_token"].as_s
        refute_equal "expired-access-token", saved["access_token"].as_s
        assert_equal server.refresh_token, saved["refresh_token"].as_s
      end
    end
  end

  def test_status_with_a_rejected_token_is_invalid
    with_server do |server|
      code, output, _error = run_cli(["auth", "status"], api_env(server, "not-the-token"))

      assert_equal 4, code
      assert_match /invalid|expired/i, output
      assert_includes output, "127.0.0.1"
      assert_includes output, "drarctl auth login"
      refute_includes output, "not-the-token"
      assert_equal ["/api/oauth/me"], server.calls.map(&.path)
    end
  end

  def test_status_with_an_unreachable_api_exits_one
    with_server do |server|
      env = api_env(server).merge({"DRAR_API_URL" => "http://127.0.0.1:1"})

      code, output, _error = run_cli(["auth", "status"], env)

      assert_equal 1, code
      assert_match /verif/i, output
      assert_match /could not reach|connection refused|unreachable/i, output
      refute_includes output, server.access_token
    end
  end

  def test_status_with_an_unreadable_session_file_exits_one
    with_session_directory do |directory|
      with_server do |server|
        path = File.join(directory, "session.json")
        File.write(path, %({"access_token": ))
        env = server_env(server).merge({"DRAR_SESSION_FILE" => path})

        code, output, _error = run_cli(["auth", "status"], env, session: stored_session(env))

        assert_equal 1, code
        assert_includes output, path
        assert_match /read/i, output
        assert_empty server.calls
      end
    end
  end

  def test_status_with_a_session_file_that_is_not_an_object_exits_one
    with_session_directory do |directory|
      with_server do |server|
        path = File.join(directory, "session.json")
        File.write(path, "[1, 2, 3]")
        env = server_env(server).merge({"DRAR_SESSION_FILE" => path})

        code, output, _error = run_cli(["auth", "status"], env, session: stored_session(env))

        assert_equal 1, code
        assert_includes output, path
        assert_match /read/i, output
        assert_empty server.calls
      end
    end
  end

  def test_status_in_json_is_one_object_on_success
    with_session_directory do |directory|
      with_server do |server|
        path = File.join(directory, "session.json")
        store_session(path, server.access_token)
        env = server_env(server).merge({"DRAR_SESSION_FILE" => path})

        code, output, error = run_cli(["auth", "status", "--format=json"], env, session: stored_session(env))

        assert_equal 0, code
        assert_empty error
        parsed = JSON.parse(output)
        assert_equal %w[
          account active_account api_url error expires_at host logged_in
          session_file status token token_scopes
        ], parsed.as_h.keys.sort!
        assert_equal "127.0.0.1", parsed["host"].as_s
        assert_equal server.api_url, parsed["api_url"].as_s
        assert_equal "yes", parsed["logged_in"].as_s
        assert_equal "1", parsed["account"].as_s
        assert_equal path, parsed["session_file"].as_s
        assert_equal "yes", parsed["active_account"].as_s
        assert_masked parsed["token"].as_s, server.access_token
        assert_equal ["user", "read:requests"], parsed["token_scopes"].as_a.map(&.as_s)
        assert_equal "2026-11-30T23:00:00Z", parsed["expires_at"].as_s
        assert_equal "ok", parsed["status"].as_s
        assert parsed["error"].raw.nil?
      end
    end
  end

  def test_status_in_json_when_signed_out
    with_server do |server|
      code, output, _error = run_cli(["auth", "status", "--format=json"], signed_out_env(server))

      assert_equal 4, code
      parsed = JSON.parse(output)
      assert_equal "signed_out", parsed["status"].as_s
      assert_equal "no", parsed["logged_in"].as_s
      assert_equal "no", parsed["active_account"].as_s
      assert_equal "127.0.0.1", parsed["host"].as_s
      assert_equal server.api_url, parsed["api_url"].as_s
      assert_empty server.calls
    end
  end

  def test_status_in_json_when_the_token_is_invalid
    with_server do |server|
      code, output, _error = run_cli(["auth", "status", "--format=json"], api_env(server, "not-the-token"))

      assert_equal 4, code
      parsed = JSON.parse(output)
      assert_equal "invalid", parsed["status"].as_s
      assert_equal "no", parsed["logged_in"].as_s
      assert_equal "no", parsed["active_account"].as_s
      refute parsed["error"].raw.nil?
    end
  end

  def test_status_in_json_when_the_api_is_unreachable
    with_server do |server|
      env = api_env(server).merge({"DRAR_API_URL" => "http://127.0.0.1:1"})

      code, output, _error = run_cli(["auth", "status", "--format=json"], env)

      assert_equal 1, code
      parsed = JSON.parse(output)
      assert_equal "unreachable", parsed["status"].as_s
      assert_equal "no", parsed["logged_in"].as_s
      assert_equal "no", parsed["active_account"].as_s
      refute parsed["error"].raw.nil?
    end
  end

  def test_status_in_json_when_the_session_file_is_unreadable
    with_session_directory do |directory|
      with_server do |server|
        path = File.join(directory, "session.json")
        File.write(path, %({"access_token": ))
        env = server_env(server).merge({"DRAR_SESSION_FILE" => path})

        code, output, _error = run_cli(["auth", "status", "--format=json"], env, session: stored_session(env))

        assert_equal 1, code
        parsed = JSON.parse(output)
        assert_equal "unreadable", parsed["status"].as_s
        assert_equal "no", parsed["logged_in"].as_s
        assert_equal "no", parsed["active_account"].as_s
        refute parsed["error"].raw.nil?
        assert_empty server.calls
      end
    end
  end

  def test_status_in_markdown_has_the_same_fields
    with_server do |server|
      code, output, _error = run_cli(["auth", "status", "--format=markdown"], api_env(server))

      assert_equal 0, code
      header = output.lines.first?
      refute_nil header
      %w[
        host api_url logged_in account session_file active_account token
        token_scopes expires_at status error
      ].each do |name|
        assert_includes header.not_nil!, name
      end
    end
  end

  def test_status_color_forces_ansi
    with_server do |server|
      code, output, _error = run_cli(["auth", "status", "--color"], api_env(server))

      assert_equal 0, code
      assert_includes output, "\e["
    end
  end

  def test_status_no_color_stays_plain
    with_server do |server|
      code, output, _error = run_cli(["auth", "status", "--no-color"], api_env(server))

      assert_equal 0, code
      refute_includes output, "\e["
    end
  end

  def test_status_verbose_traces_the_me_request
    with_server do |server|
      code, output, error = run_cli(["auth", "status", "--verbose"], api_env(server))

      assert_equal 0, code
      assert_includes output, "Logged in"
      assert_includes error, "/api/oauth/me"
      assert_includes error, "Request method=GET"
      assert_includes error, "Response status=200 OK"
      refute_includes output, server.access_token
    end
  end

  def test_auth_help_lists_status
    code, output, error = run_cli(["auth", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    line = output.lines.find(&.strip.starts_with?("status:"))
    refute_nil line
    assert line.not_nil!.strip.size > "status:".size
  end

  def test_status_help_prints_the_usage_line
    code, output, error = run_cli(["auth", "status", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "Usage: drarctl auth status [flags]"
  end

  def test_status_takes_no_arguments
    code, output, error = run_cli(["auth", "status", "extra"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match /takes no arguments/, error
  end

  def test_status_hides_a_short_token
    with_server do |server|
      server.path_failures["/api/oauth/me"] = {HTTP::Status::OK, %({"user_id": 1})}
      token = "abcdefghijkl"
      session = Drar::Session.new(access_token: token)

      code, output, _error = run_cli(["auth", "status"], server_env(server), session: session)

      assert_equal 0, code
      assert_equal 12, token.size
      refute_equal token, token_line(output)
      refute_includes output, token
    end
  end

  def test_status_names_an_unreadable_session_file_once
    with_session_directory do |directory|
      path = File.join(directory, "session.json")
      File.write(path, %({"access_token": ))
      env = {
        "DRAR_API_URL"      => "http://127.0.0.1:1",
        "DRAR_SESSION_FILE" => path,
        "DRAR_CACHE_DIR"    => File.join(directory, "cache"),
      }
      session = Drar::Session.open(env, IO::Memory.new, IO::Memory.new)

      code, output, _error = run_cli(["auth", "status"], env, session: session)

      assert_equal 1, code
      assert_includes output, path
      assert_equal 1, output.scan(/not readable/).size
    end
  end

  def test_status_is_read_only_when_the_api_is_unreachable
    with_session_directory do |directory|
      path = File.join(directory, "session.json")
      store_session(
        path,
        "expired-access-token",
        refresh_token: "stored-refresh-token",
        expires_at: Time.utc(2020, 1, 1),
      )
      env = {
        "DRAR_API_URL"      => "http://127.0.0.1:1",
        "DRAR_SESSION_FILE" => path,
        "DRAR_CACHE_DIR"    => File.join(directory, "cache"),
      }
      session = Drar::Session.open(env, IO::Memory.new, IO::Memory.new)

      code, output, _error = run_cli(["auth", "status"], env, session: session)

      assert_equal 4, code
      assert_match /expired/i, output
      assert File.exists?(path)
      saved = JSON.parse(File.read(path))
      assert_equal "expired-access-token", saved["access_token"].as_s
      assert_equal "stored-refresh-token", saved["refresh_token"].as_s
    end
  end

  def test_status_refreshes_an_expired_token_with_a_working_api
    with_session_directory do |directory|
      with_server do |server|
        path = File.join(directory, "session.json")
        refresh_token = server.refresh_token
        store_session(
          path,
          "expired-access-token",
          refresh_token: refresh_token,
          expires_at: Time.utc(2020, 1, 1),
        )
        env = server_env(server).merge({"DRAR_SESSION_FILE" => path})
        session = Drar::Session.open(env, IO::Memory.new, IO::Memory.new)

        code, _output, _error = run_cli(["auth", "status"], env, session: session)

        assert_equal 0, code
        assert File.exists?(path)
        saved = JSON.parse(File.read(path))
        refute_equal "expired-access-token", saved["access_token"].as_s
        assert_equal server.access_token, saved["access_token"].as_s
        refute_equal refresh_token, saved["refresh_token"].as_s
        assert_equal server.refresh_token, saved["refresh_token"].as_s
      end
    end
  end

  def test_status_does_not_accept_a_me_body_that_is_not_an_account
    ["[]", "null", %("hello"), "{}", %({"data":[]})].each do |body|
      with_server do |server|
        server.path_failures["/api/oauth/me"] = {HTTP::Status::OK, body}

        code, output, _error = run_cli(["auth", "status", "--format=json"], api_env(server))

        assert_equal 1, code, "body #{body}"
        parsed = JSON.parse(output)
        refute_equal "ok", parsed["status"].as_s, "body #{body}"
        assert_equal "no", parsed["logged_in"].as_s, "body #{body}"
        refute parsed["error"].raw.nil?, "body #{body}"
      end
    end
  end

  def test_status_reports_a_server_error_as_unreachable
    with_server do |server|
      server.path_failures["/api/oauth/me"] = {HTTP::Status::INTERNAL_SERVER_ERROR, %({"error":"boom"})}

      code, output, _error = run_cli(["auth", "status", "--format=json"], api_env(server))

      assert_equal 1, code
      parsed = JSON.parse(output)
      assert_equal "unreachable", parsed["status"].as_s
      refute parsed["error"].raw.nil?
    end
  end

  def test_status_with_an_unknown_format_is_a_usage_error_before_any_call
    with_server do |server|
      code, output, error = run_cli(["auth", "status", "--format=bogus"], api_env(server))

      assert_equal 2, code
      assert_empty output
      assert_match /unknown format/, error
      assert_empty server.calls
    end
  end
end
