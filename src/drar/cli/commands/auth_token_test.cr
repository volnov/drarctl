require "file_utils"
require "json"
require "minitest/autorun"
require "random/secure"

require "../../cli"
require "../test_helper"

# :nodoc:
class CLICommandsAuthTokenTest < Minitest::Test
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
    directory = File.join(Dir.tempdir, "drarctl-auth-token-test-#{Process.pid}-#{Random::Secure.hex(8)}")
    Dir.mkdir_p(directory)

    begin
      yield directory
    ensure
      FileUtils.rm_rf(directory)
    end
  end

  # Writes a plain session file, the shape `auth login` leaves behind. A field
  # left at its default is written as null, which the session reads as unset.
  private def store_session(
    path : String,
    access_token : String? = nil,
    refresh_token : String? = nil,
    expires_at : Time? = nil,
    client_id : String? = "fake-client-id",
  ) : Nil
    Drar::SessionFile.new(path).write(JSON.build do |json|
      json.object do
        json.field "access_token", access_token
        json.field "refresh_token", refresh_token
        json.field "expires_at", expires_at.try(&.to_utc.to_rfc3339)
        json.field "client_id", client_id
      end
    end)
  end

  # The calls the fake server answered on *path*.
  private def calls_to(server : Drar::Fake::Server, path : String) : Array(Drar::Fake::Call)
    server.calls.select { |call| call.path == path }
  end

  def test_token_prints_an_in_memory_session_token
    with_server do |server|
      session = Drar::Session.new(access_token: "in-memory-token")

      code, output, error = run_cli(["auth", "token"], server_env(server), session: session)

      assert_equal 0, code
      assert_equal "in-memory-token\n", output
      assert_empty error
      assert_empty server.calls
    end
  end

  def test_token_prints_the_environment_token
    with_server do |server|
      env = server_env(server).merge({"DRAR_ACCESS_TOKEN" => "environment-token"})

      code, output, error = run_cli(["auth", "token"], env)

      assert_equal 0, code
      assert_equal "environment-token\n", output
      assert_empty error
      assert_empty server.calls
    end
  end

  def test_token_prints_a_plain_session_file_token
    with_session_directory do |directory|
      with_server do |server|
        path = File.join(directory, "session.json")
        store_session(path, "file-access-token", refresh_token: "file-refresh-token")
        env = server_env(server).merge({"DRAR_SESSION_FILE" => path})

        code, output, error = run_cli(["auth", "token"], env, session: stored_session(env))

        assert_equal 0, code
        assert_equal "file-access-token\n", output
        assert_empty error
        assert_empty server.calls
      end
    end
  end

  def test_token_prints_the_default_encrypted_session_token
    with_session_directory do |directory|
      with_server do |server|
        env = {
          "DRAR_API_URL"    => server.api_url,
          "DRAR_CACHE_DIR"  => cache_dir(server),
          "XDG_STATE_HOME"  => File.join(directory, "state"),
          "XDG_CONFIG_HOME" => File.join(directory, "config"),
          "TMPDIR"          => File.join(directory, "tmp"),
        }
        Drar::Session.new(file: Drar::SessionFile.from_env(env)).store("encrypted-access-token")
        path = File.join(directory, "state", "drarctl", "session.json")
        assert_includes File.read(path), "drarctl_session"
        refute_includes File.read(path), "encrypted-access-token"

        code, output, error = run_cli(
          ["auth", "token"],
          env,
          session: Drar::Session.open(env, IO::Memory.new, IO::Memory.new),
        )

        assert_equal 0, code
        assert_equal "encrypted-access-token\n", output
        assert_empty error
        assert_empty server.calls
      end
    end
  end

  def test_token_prints_a_short_token_in_full
    with_server do |server|
      session = Drar::Session.new(access_token: "abcdefghijkl")

      code, output, error = run_cli(["auth", "token"], server_env(server), session: session)

      assert_equal 0, code
      assert_equal "abcdefghijkl\n", output
      refute_includes output, "*"
      assert_empty error
      assert_empty server.calls
    end
  end

  def test_token_refreshes_an_expired_token_from_a_file
    with_session_directory do |directory|
      with_server do |server|
        path = File.join(directory, "session.json")
        store_session(
          path,
          "expired-access-token",
          refresh_token: server.refresh_token,
          expires_at: Time.utc(2020, 1, 1),
          client_id: "fake-client-id",
        )
        env = server_env(server).merge({"DRAR_SESSION_FILE" => path})

        code, output, error = run_cli(["auth", "token"], env, session: stored_session(env))

        assert_equal 0, code
        assert_equal "#{server.access_token}\n", output
        assert_empty error
        token_calls = calls_to(server, "/api/oauth/token")
        assert_equal 1, token_calls.size
        assert_equal "POST", token_calls.first.method
        refute_includes server.calls.map(&.path), "/api/oauth/me"

        saved = JSON.parse(File.read(path))
        assert_equal server.access_token, saved["access_token"].as_s
        assert_equal server.refresh_token, saved["refresh_token"].as_s
      end
    end
  end

  def test_token_refreshes_when_only_a_refresh_token_is_stored
    with_session_directory do |directory|
      with_server do |server|
        path = File.join(directory, "session.json")
        store_session(path, refresh_token: server.refresh_token)
        env = server_env(server).merge({"DRAR_SESSION_FILE" => path})

        code, output, error = run_cli(["auth", "token"], env, session: stored_session(env))

        assert_equal 0, code
        assert_equal "#{server.access_token}\n", output
        assert_empty error
        assert_equal 1, calls_to(server, "/api/oauth/token").size
      end
    end
  end

  def test_token_with_an_expired_token_and_no_refresh_token_is_expired
    with_session_directory do |directory|
      with_server do |server|
        path = File.join(directory, "session.json")
        store_session(path, "expired-access-token", expires_at: Time.utc(2020, 1, 1))
        env = server_env(server).merge({"DRAR_SESSION_FILE" => path})

        code, output, error = run_cli(["auth", "token"], env, session: stored_session(env))

        assert_equal 4, code
        assert_empty output
        assert_match /expired/i, error
        assert_includes error, "drarctl auth login"
        assert_empty server.calls
      end
    end
  end

  def test_token_without_a_session_is_not_signed_in
    with_session_directory do |directory|
      with_server do |server|
        env = server_env(server).merge({"DRAR_SESSION_FILE" => File.join(directory, "session.json")})

        code, output, error = run_cli(["auth", "token"], env, session: stored_session(env))

        assert_equal 4, code
        assert_empty output
        assert_match /not signed in/i, error
        assert_includes error, "drarctl auth login"
        assert_empty server.calls
      end
    end
  end

  def test_token_with_a_refused_refresh_is_a_missing_credential
    with_session_directory do |directory|
      with_server do |server|
        server.token_failure = HTTP::Status::BAD_REQUEST
        server.token_failure_body = %({"error":"invalid_grant","error_description":"the refresh token is no good"})
        path = File.join(directory, "session.json")
        store_session(
          path,
          "expired-access-token",
          refresh_token: server.refresh_token,
          expires_at: Time.utc(2020, 1, 1),
          client_id: "fake-client-id",
        )
        env = server_env(server).merge({"DRAR_SESSION_FILE" => path})

        code, output, error = run_cli(["auth", "token"], env, session: stored_session(env))

        assert_equal 4, code
        assert_empty output
        assert_match /refus/i, error
        assert_includes error, "drarctl auth login"
        assert_equal 1, calls_to(server, "/api/oauth/token").size
      end
    end
  end

  def test_token_with_an_unreachable_api_while_refreshing_is_a_missing_credential
    with_session_directory do |directory|
      with_server do |server|
        path = File.join(directory, "session.json")
        store_session(
          path,
          "expired-access-token",
          refresh_token: "stored-refresh-token",
          expires_at: Time.utc(2020, 1, 1),
          client_id: "fake-client-id",
        )
        env = server_env(server).merge({
          "DRAR_SESSION_FILE" => path,
          "DRAR_API_URL"      => "http://127.0.0.1:1",
        })

        code, output, error = run_cli(["auth", "token"], env, session: stored_session(env))

        assert_equal 4, code
        assert_empty output
        assert_match /could not be refreshed/i, error
        assert_includes error, "drarctl auth login"
        assert_empty server.calls
      end
    end
  end

  def test_token_with_an_unreadable_session_file_exits_one
    with_session_directory do |directory|
      with_server do |server|
        path = File.join(directory, "session.json")
        File.write(path, %({"access_token": ))
        env = server_env(server).merge({"DRAR_SESSION_FILE" => path})

        code, output, error = run_cli(["auth", "token"], env, session: stored_session(env))

        assert_equal 1, code
        assert_empty output
        assert_includes error, path
        assert_match /not readable/i, error
        assert_empty server.calls
      end
    end
  end

  def test_token_verbose_traces_the_refresh_without_the_tokens
    with_session_directory do |directory|
      with_server do |server|
        path = File.join(directory, "session.json")
        old_access = "expired-access-token"
        old_refresh = server.refresh_token
        store_session(
          path,
          old_access,
          refresh_token: old_refresh,
          expires_at: Time.utc(2020, 1, 1),
          client_id: "fake-client-id",
        )
        env = server_env(server).merge({"DRAR_SESSION_FILE" => path})

        code, output, error = run_cli(["auth", "token", "--verbose"], env, session: stored_session(env))

        new_access = server.access_token
        new_refresh = server.refresh_token

        assert_equal 0, code
        assert_equal "#{new_access}\n", output
        assert_includes error, "/api/oauth/token"
        assert_includes error, "Request method=POST"
        refute_includes error, old_access
        refute_includes error, old_refresh
        refute_includes error, new_access
        refute_includes error, new_refresh
      end
    end
  end

  def test_token_in_json_still_prints_only_the_token
    with_server do |server|
      session = Drar::Session.new(access_token: "json-format-token")

      code, output, error = run_cli(["auth", "token", "--format=json"], server_env(server), session: session)

      assert_equal 0, code
      assert_equal "json-format-token\n", output
      assert_empty error
      assert_empty server.calls
    end
  end

  def test_token_verbose_masks_a_refresh_token_echoed_in_an_error_body
    with_session_directory do |directory|
      with_server do |server|
        server.token_failure = HTTP::Status::BAD_REQUEST
        server.token_failure_body = %({"error":"invalid_grant","error_description":"bad refresh token #{server.refresh_token}"})
        path = File.join(directory, "session.json")
        store_session(
          path,
          "expired-access-token",
          refresh_token: server.refresh_token,
          expires_at: Time.utc(2020, 1, 1),
          client_id: "fake-client-id",
        )
        env = server_env(server).merge({"DRAR_SESSION_FILE" => path})

        code, output, error = run_cli(["auth", "token", "--verbose"], env, session: stored_session(env))

        assert_equal 4, code
        assert_empty output
        assert_includes error, "/api/oauth/token"
        refute_includes error, server.refresh_token
      end
    end
  end

  def test_token_verbose_masks_a_token_echoed_in_a_response_header
    with_session_directory do |directory|
      with_server do |server|
        refresh = server.refresh_token
        server.response_headers["X-Debug"] = refresh
        path = File.join(directory, "session.json")
        store_session(
          path,
          "expired-access-token",
          refresh_token: refresh,
          expires_at: Time.utc(2020, 1, 1),
          client_id: "fake-client-id",
        )
        env = server_env(server).merge({"DRAR_SESSION_FILE" => path})

        code, output, error = run_cli(["auth", "token", "--verbose"], env, session: stored_session(env))

        assert_equal 0, code
        assert_equal "#{server.access_token}\n", output
        assert_includes error, "X-Debug"
        refute_includes error, refresh
      end
    end
  end

  def test_token_refreshing_an_encrypted_session_keeps_it_encrypted
    with_session_directory do |directory|
      with_server do |server|
        env = server_env(server).merge({
          "XDG_STATE_HOME"  => File.join(directory, "state"),
          "XDG_CONFIG_HOME" => File.join(directory, "config"),
          "TMPDIR"          => File.join(directory, "tmp"),
        })
        Drar::SessionFile.from_env(env).write(JSON.build do |json|
          json.object do
            json.field "access_token", "expired-access-token"
            json.field "refresh_token", server.refresh_token
            json.field "expires_at", Time.utc(2020, 1, 1).to_utc.to_rfc3339
            json.field "client_id", "fake-client-id"
          end
        end)

        code, output, error = run_cli(
          ["auth", "token"],
          env,
          session: Drar::Session.open(env, IO::Memory.new, IO::Memory.new),
        )

        assert_equal 0, code
        assert_equal "#{server.access_token}\n", output
        assert_empty error
        text = File.read(File.join(directory, "state", "drarctl", "session.json"))
        assert_includes text, "drarctl_session"
        refute_includes text, server.access_token
        refute_includes text, server.refresh_token
      end
    end
  end

  def test_token_with_a_token_endpoint_server_error_is_a_missing_credential
    with_session_directory do |directory|
      with_server do |server|
        server.token_failure = HTTP::Status::INTERNAL_SERVER_ERROR
        server.token_failure_body = %({"error":"server_error"})
        path = File.join(directory, "session.json")
        old_refresh = server.refresh_token
        store_session(
          path,
          "expired-access-token",
          refresh_token: old_refresh,
          expires_at: Time.utc(2020, 1, 1),
          client_id: "fake-client-id",
        )
        env = server_env(server).merge({"DRAR_SESSION_FILE" => path})

        code, output, error = run_cli(["auth", "token"], env, session: stored_session(env))

        assert_equal 4, code
        assert_empty output
        assert_match /failed to refresh/i, error
        assert_includes error, "drarctl auth login"
        refute_includes error, old_refresh
      end
    end
  end

  def test_token_with_a_multiline_stored_token_is_refused
    with_session_directory do |directory|
      with_server do |server|
        path = File.join(directory, "session.json")
        store_session(path, "first-line\nsecond-line")
        env = server_env(server).merge({"DRAR_SESSION_FILE" => path})

        code, output, error = run_cli(["auth", "token"], env, session: stored_session(env))

        assert_equal 1, code
        assert_empty output
        assert_match /not printable|control/i, error
        assert_includes error, "drarctl auth login"
        refute_includes output, "first-line"
        refute_includes output, "second-line"
        refute_includes error, "first-line"
        refute_includes error, "second-line"
      end
    end
  end

  def test_auth_help_lists_token
    code, output, error = run_cli(["auth", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    line = output.lines.find(&.strip.starts_with?("token:"))
    refute_nil line
    assert line.not_nil!.strip.size > "token:".size
  end

  def test_token_help_prints_the_usage_line
    code, output, error = run_cli(["auth", "token", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "Usage: drarctl auth token [flags]"
  end

  def test_token_takes_no_arguments
    code, output, error = run_cli(["auth", "token", "extra"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match /takes no arguments/, error
  end
end
