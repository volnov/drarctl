require "c/unistd"
require "file_utils"
require "json"
require "minitest/autorun"
require "random/secure"

require "../cli"
require "./test_helper"

# :nodoc:
class SessionFileHookedInput < IO::Memory
  @reads : Int32 = 0

  def initialize(text : String, @trigger_on : Int32, @action : Proc(Nil))
    super(text.bytesize)
    print text
    rewind
  end

  def gets : String?
    @reads += 1
    @action.call if @reads == @trigger_on
    super
  end
end

# :nodoc:
class CLISessionFileTest < Minitest::Test
  include Drar::CLI::TestHelper

  private def login_args : Array(String)
    ["auth", "login", "--client-id=#{Drar::Fake::Server::CLIENT_ID}"]
  end

  private def with_session_directory(&)
    directory = File.join(Dir.tempdir, "drarctl-cli-session-test-#{Process.pid}-#{Random::Secure.hex(8)}")
    Dir.mkdir_p(directory)

    begin
      yield directory
    ensure
      FileUtils.rm_rf(directory)
    end
  end

  # Runs the real dispatcher with no session given, so it opens the file the
  # environment names, the way the binary does.
  private def run_persisted_cli(args : Array(String), env : Hash(String, String)) : {Int32, String, String}
    output = IO::Memory.new
    error = IO::Memory.new
    code = Drar::CLI.run(args, output, error, env, Drar::CLI::COMMANDS, IO::Memory.new)

    {code, output.to_s, error.to_s}
  end

  private def store_encrypted(path : String, passphrase : String) : Nil
    file = Drar::SessionFile.new(path, passphrase)
    Drar::Session.new(file: file).store("secret-access-token", "secret-refresh-token", 60, "client-42")
  end

  private def store_session(
    path : String,
    access_token : String,
    refresh_token : String,
    expires_at : Time,
    client_id : String,
  ) : Nil
    Drar::SessionFile.new(path).write(JSON.build do |json|
      json.object do
        json.field "access_token", access_token
        json.field "refresh_token", refresh_token
        json.field "expires_at", expires_at.to_utc.to_rfc3339
        json.field "client_id", client_id
      end
    end)
  end

  def test_a_login_file_signs_the_next_run_in
    with_session_directory do |directory|
      with_server do |server|
        path = File.join(directory, "session.json")
        env = signed_out_env(server).merge({"DRAR_SESSION_FILE" => path})

        code, _output, _error = run_persisted_cli(login_args, env)
        assert_equal 0, code
        assert File.exists?(path)

        code, output, error = run_persisted_cli(["auth", "me"], env)
        assert_equal 0, code
        assert_empty error
        assert_includes output, "user_id        1"
        assert_includes output, "client_id      #{Drar::Fake::Server::CLIENT_ID}"

        code, output, error = run_persisted_cli(["info"], env)
        assert_equal 0, code
        assert_empty error
        assert_includes output, "signed_in      yes"
        assert_includes output, "access_token   #{server.access_token}"
        assert_includes output, "refresh_token  #{server.refresh_token}"
        assert_includes output, "client_id      #{Drar::Fake::Server::CLIENT_ID}"
        expires = output.lines.find(&.starts_with?("expires_at")).not_nil!
        assert_match /\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}/, expires
      end
    end
  end

  def test_login_writes_the_file_and_logout_removes_it
    with_session_directory do |directory|
      with_server do |server|
        path = File.join(directory, "session.json")
        env = signed_out_env(server).merge({"DRAR_SESSION_FILE" => path})

        code, _output, _error = run_persisted_cli(login_args, env)
        assert_equal 0, code
        assert File.exists?(path)

        code, output, error = run_persisted_cli(["auth", "logout"], env)

        assert_equal 0, code
        assert_equal "Signed out.\n", output
        assert_empty error
        refute File.exists?(path)
      end
    end
  end

  def test_an_environment_token_beats_the_file_and_leaves_it_unchanged
    with_session_directory do |directory|
      with_server do |server|
        path = File.join(directory, "session.json")
        Drar::SessionFile.new(path).write(
          %({"access_token":"file-access-token","refresh_token":"file-refresh-token"}),
        )
        before = File.read(path)
        env = api_env(server).merge({"DRAR_SESSION_FILE" => path})

        code, output, error = run_persisted_cli(["auth", "me"], env)

        assert_equal 0, code
        assert_empty error
        assert_includes output, "user_id        1"
        assert_equal "Bearer #{server.access_token}", server.calls.last.headers["Authorization"]?
        assert_equal before, File.read(path)
      end
    end
  end

  def test_a_login_passphrase_encrypts_the_file_and_a_later_run_decrypts_it
    with_session_directory do |directory|
      with_server do |server|
        path = File.join(directory, "session.json")
        env = signed_out_env(server).merge({
          "DRAR_SESSION_FILE" => path,
          "DRAR_PASSPHRASE"   => "correct horse",
        })

        code, _output, _error = run_persisted_cli(login_args, env)
        assert_equal 0, code

        text = File.read(path)
        assert_equal 1, JSON.parse(text)["drarctl_session"].as_i
        refute_includes text, server.access_token
        refute_includes text, server.refresh_token

        code, output, error = run_persisted_cli(["auth", "me"], env)
        assert_equal 0, code
        assert_empty error
        assert_includes output, "user_id        1"
      end
    end
  end

  def test_an_encrypted_file_without_a_passphrase_fails_with_the_file_error
    with_session_directory do |directory|
      with_server do |server|
        path = File.join(directory, "session.json")
        store_encrypted(path, "correct horse")
        env = signed_out_env(server).merge({"DRAR_SESSION_FILE" => path})

        code, output, error = run_persisted_cli(["auth", "me"], env)

        assert_equal 1, code
        assert_empty output
        assert_includes error, path
        assert_match "encrypted", error
        assert_includes error, "DRAR_PASSPHRASE"
        assert_empty server.calls
      end
    end
  end

  def test_commands_that_need_no_token_ignore_the_encrypted_file
    with_session_directory do |directory|
      path = File.join(directory, "session.json")
      store_encrypted(path, "correct horse")
      env = {"DRAR_SESSION_FILE" => path}

      code, output, error = run_persisted_cli(["version"], env)

      assert_equal 0, code
      assert_empty error
      assert_includes output, "drarctl version"

      code, output, error = run_persisted_cli(["--help"], env)

      assert_equal 0, code
      assert_empty error
      assert_includes output, "USAGE"
    end
  end

  def test_logout_forgets_an_encrypted_file_it_cannot_unlock
    with_session_directory do |directory|
      with_server do |server|
        path = File.join(directory, "session.json")
        store_encrypted(path, "correct horse")
        env = signed_out_env(server).merge({"DRAR_SESSION_FILE" => path})

        code, output, error = run_persisted_cli(["auth", "logout"], env)

        assert_equal 0, code
        assert_equal "Signed out.\n", output
        assert_empty error
        refute File.exists?(path)
      end
    end
  end

  def test_a_corrupt_file_fails_without_a_crash
    with_session_directory do |directory|
      with_server do |server|
        path = File.join(directory, "session.json")
        File.write(path, "{not json")
        env = signed_out_env(server).merge({"DRAR_SESSION_FILE" => path})

        code, output, error = run_persisted_cli(["requests", "list"], env)

        assert_equal 1, code
        assert_empty output
        assert_includes error, path
        assert_match "not readable", error
        refute_includes error, "Unhandled"
        refute_includes error, "Exception"
        assert_empty server.calls
      end
    end
  end

  def test_a_corrupt_file_does_not_block_signing_in
    with_session_directory do |directory|
      with_server do |server|
        path = File.join(directory, "session.json")
        File.write(path, "{not json")
        env = signed_out_env(server).merge({"DRAR_SESSION_FILE" => path})

        code, output, _error = run_persisted_cli(login_args, env)

        assert_equal 0, code
        assert_includes output, "user_id"
        assert_equal server.access_token, JSON.parse(File.read(path))["access_token"].as_s

        code, output, error = run_persisted_cli(["auth", "me"], env)

        assert_equal 0, code
        assert_includes output, "user_id"
        assert_empty error
      end
    end
  end

  def test_a_refresh_is_written_back_to_the_file
    with_session_directory do |directory|
      with_server do |server|
        path = File.join(directory, "session.json")
        env = signed_out_env(server).merge({"DRAR_SESSION_FILE" => path})
        store_session(
          path,
          server.access_token,
          server.refresh_token,
          Time.utc - 60.seconds,
          Drar::Fake::Server::CLIENT_ID,
        )
        expired = server.access_token

        code, output, error = run_persisted_cli(["requests", "list"], env)

        assert_equal 0, code
        assert_empty error
        assert_includes output, "Tourniquet"
        assert_equal 1, server.calls.count { |call| call.path == Drar::Client::TOKEN_PATH }

        stored = JSON.parse(File.read(path))
        assert_equal server.access_token, stored["access_token"].as_s
        refute_equal expired, stored["access_token"].as_s
        assert_equal server.refresh_token, stored["refresh_token"].as_s
      end
    end
  end

  def test_a_verbose_refresh_trace_does_not_print_the_tokens
    with_session_directory do |directory|
      with_server do |server|
        path = File.join(directory, "session.json")
        refresh = server.refresh_token
        store_session(
          path,
          server.access_token,
          refresh,
          Time.utc - 60.seconds,
          Drar::Fake::Server::CLIENT_ID,
        )
        env = signed_out_env(server).merge({"DRAR_SESSION_FILE" => path})

        code, _output, error = run_persisted_cli(["requests", "list", "--verbose"], env)

        assert_equal 0, code
        assert_includes error, "Request method=POST "
        assert_includes error, "#{server.api_url}#{Drar::Client::TOKEN_PATH}"
        assert_includes error, "Response status=200 OK"
        refute_includes error, refresh
        refute_includes error, server.refresh_token
        refute_includes error, server.access_token
      end
    end
  end

  def test_a_refused_request_on_a_valid_token_is_not_refreshed
    with_session_directory do |directory|
      with_server do |server|
        path = File.join(directory, "session.json")
        env = signed_out_env(server).merge({"DRAR_SESSION_FILE" => path})

        code, _output, _error = run_persisted_cli(login_args, env)
        assert_equal 0, code
        stale = server.access_token
        token_calls = server.calls.count { |call| call.path == Drar::Client::TOKEN_PATH }
        server.rotate_access_token!

        code, output, error = run_persisted_cli(["requests", "list"], env)

        assert_equal 4, code
        assert_empty output
        assert_match "refused the credentials", error
        assert_equal token_calls, server.calls.count { |call| call.path == Drar::Client::TOKEN_PATH }

        stored = JSON.parse(File.read(path))
        assert_equal stale, stored["access_token"].as_s
        refute_equal server.access_token, stored["access_token"].as_s
      end
    end
  end

  def test_a_refused_refresh_keeps_the_session_file
    with_session_directory do |directory|
      with_server do |server|
        path = File.join(directory, "session.json")
        env = signed_out_env(server).merge({"DRAR_SESSION_FILE" => path})
        store_session(
          path,
          "access-before-refresh",
          "not-the-refresh-token",
          Time.utc - 60.seconds,
          Drar::Fake::Server::CLIENT_ID,
        )

        code, output, error = run_persisted_cli(["requests", "list"], env)

        assert_equal 4, code
        assert_empty output
        assert_match "API refused the refresh token", error
        assert File.exists?(path)

        stored = JSON.parse(File.read(path))
        assert_equal "access-before-refresh", stored["access_token"].as_s
        assert_equal "not-the-refresh-token", stored["refresh_token"].as_s
      end
    end
  end

  def test_a_server_error_from_the_token_endpoint_keeps_the_session
    with_session_directory do |directory|
      with_server do |server|
        path = File.join(directory, "session.json")
        store_session(
          path,
          "access-before-refresh",
          server.refresh_token,
          Time.utc - 60.seconds,
          Drar::Fake::Server::CLIENT_ID,
        )
        before = JSON.parse(File.read(path))
        server.token_failure = HTTP::Status::INTERNAL_SERVER_ERROR
        server.token_failure_body = %({"success":false,"error":{"code":"server_error","message":"boom"}})
        env = signed_out_env(server).merge({"DRAR_SESSION_FILE" => path})

        code, output, error = run_persisted_cli(["requests", "list"], env)

        assert_equal 4, code
        assert_empty output
        assert_match "failed to refresh", error
        assert File.exists?(path)

        stored = JSON.parse(File.read(path))
        assert_equal before["access_token"], stored["access_token"]
        assert_equal before["refresh_token"], stored["refresh_token"]
        assert_equal before["client_id"], stored["client_id"]
      end
    end
  end

  def test_a_client_error_from_the_token_endpoint_keeps_the_session
    with_session_directory do |directory|
      with_server do |server|
        path = File.join(directory, "session.json")
        store_session(
          path,
          "access-before-refresh",
          server.refresh_token,
          Time.utc - 60.seconds,
          Drar::Fake::Server::CLIENT_ID,
        )
        before = JSON.parse(File.read(path))
        server.token_failure = HTTP::Status::FORBIDDEN
        server.token_failure_body = %({"message":"forbidden"})
        env = signed_out_env(server).merge({"DRAR_SESSION_FILE" => path})

        code, output, error = run_persisted_cli(["requests", "list"], env)

        assert_equal 4, code
        assert_empty output
        assert_match "API refused the refresh token", error
        assert File.exists?(path)

        stored = JSON.parse(File.read(path))
        assert_equal before["access_token"], stored["access_token"]
        assert_equal before["refresh_token"], stored["refresh_token"]
      end
    end
  end

  def test_a_refresh_keeps_an_encrypted_session_encrypted
    passphrase = "correct horse"

    with_session_directory do |directory|
      with_server do |server|
        path = File.join(directory, "session.json")
        Drar::SessionFile.new(path, passphrase).write(JSON.build do |json|
          json.object do
            json.field "access_token", server.access_token
            json.field "refresh_token", server.refresh_token
            json.field "expires_at", (Time.utc - 60.seconds).to_utc.to_rfc3339
            json.field "client_id", Drar::Fake::Server::CLIENT_ID
          end
        end)
        env = signed_out_env(server).merge({
          "DRAR_SESSION_FILE" => path,
          "DRAR_PASSPHRASE"   => passphrase,
        })

        code, output, error = run_persisted_cli(["requests", "list"], env)

        assert_equal 0, code
        assert_includes output, "Tourniquet"
        assert_empty error
        assert File.read(path).starts_with?(%({"drarctl_session))

        code, output, error = run_persisted_cli(["info"], env)

        assert_equal 0, code
        assert_empty error
        access = output.lines.find(&.starts_with?("access_token")).not_nil!
        assert_equal "access_token   #{server.access_token}", access.strip
      end
    end
  end

  def test_a_missing_file_is_not_signed_in
    with_session_directory do |directory|
      with_server do |server|
        path = File.join(directory, "absent.json")
        env = signed_out_env(server).merge({"DRAR_SESSION_FILE" => path})

        code, output, error = run_persisted_cli(["auth", "me"], env)

        assert_equal 4, code
        assert_empty output
        assert_match "not signed in", error
        assert_empty server.calls
        refute File.exists?(path)
      end
    end
  end

  def test_a_session_file_whose_root_is_not_an_object_fails_cleanly
    with_session_directory do |directory|
      with_server do |server|
        path = File.join(directory, "session.json")
        env = signed_out_env(server).merge({"DRAR_SESSION_FILE" => path})

        ["[1,2,3]", %("text"), "null"].each do |payload|
          File.write(path, payload)

          code, output, error = run_persisted_cli(["auth", "me"], env)

          assert_equal 1, code, "for #{payload}"
          assert_empty output
          assert_includes error, path
          assert_match "not readable", error
          refute_includes error, "Unhandled"
          refute_includes error, "Exception"
        end
      end
    end
  end

  def test_a_non_string_access_token_is_unreadable
    with_session_directory do |directory|
      with_server do |server|
        path = File.join(directory, "session.json")
        File.write(path, %({"access_token": 42}))
        env = signed_out_env(server).merge({"DRAR_SESSION_FILE" => path})

        code, output, error = run_persisted_cli(["requests", "list"], env)

        assert_equal 1, code
        assert_empty output
        assert_includes error, path
        assert_match "access_token is not a string", error
      end
    end
  end

  def test_an_invalid_expires_at_is_unreadable
    with_session_directory do |directory|
      with_server do |server|
        path = File.join(directory, "session.json")
        File.write(path, %({"access_token":"access-42","expires_at":"yesterday"}))
        env = signed_out_env(server).merge({"DRAR_SESSION_FILE" => path})

        code, output, error = run_persisted_cli(["requests", "list"], env)

        assert_equal 1, code
        assert_empty output
        assert_includes error, path
        assert_match "expires_at is not a timestamp", error
      end
    end
  end

  def test_logout_succeeds_when_the_file_cannot_be_removed
    skip "root can remove a file from a read-only directory" if LibC.getuid == 0

    with_session_directory do |directory|
      with_server do |server|
        path = File.join(directory, "session.json")
        store_session(
          path,
          server.access_token,
          server.refresh_token,
          Time.utc + 1.minute,
          Drar::Fake::Server::CLIENT_ID,
        )
        env = signed_out_env(server).merge({"DRAR_SESSION_FILE" => path})
        File.chmod(directory, 0o500)

        begin
          code, output, error = run_persisted_cli(["auth", "logout"], env)

          assert_equal 0, code
          assert_equal "Signed out.\n", output
          assert_equal "drarctl: the tokens were forgotten, but the session file is still on disk.\n", error
          assert File.exists?(path)
        ensure
          File.chmod(directory, 0o700)
        end
      end
    end
  end

  def test_login_refuses_to_downgrade_an_encrypted_file
    with_session_directory do |directory|
      with_server do |server|
        path = File.join(directory, "session.json")
        store_encrypted(path, "correct horse")
        before = File.read(path)
        env = signed_out_env(server).merge({"DRAR_SESSION_FILE" => path})

        code, output, error = run_persisted_cli(login_args, env)

        assert_equal 1, code
        assert_empty output
        assert_match "is encrypted", error
        assert_equal before, File.read(path)
        assert File.read(path).starts_with?(%({"drarctl_session"))
      end
    end
  end

  def test_the_shell_uses_a_session_file_replaced_between_commands
    with_session_directory do |directory|
      with_server do |server|
        path = File.join(directory, "session.json")
        store_session(
          path,
          server.access_token,
          server.refresh_token,
          Time.utc + 1.minute,
          Drar::Fake::Server::CLIENT_ID,
        )
        old_token = server.access_token
        env = signed_out_env(server).merge({"DRAR_SESSION_FILE" => path})
        output = IO::Memory.new
        error = IO::Memory.new
        input = SessionFileHookedInput.new("auth me\nauth me\nexit\n", 2, -> {
          new_token = server.rotate_access_token!
          store_session(
            path,
            new_token,
            server.refresh_token,
            Time.utc + 1.minute,
            Drar::Fake::Server::CLIENT_ID,
          )
        })
        session = Drar::Session.open(env, input, error)

        code = Drar::CLI.shell(output, error, env, Drar::CLI::COMMANDS, input, session)

        assert_equal 0, code
        refute_includes error.to_s, "(exit "
        authorizations = server.calls
          .select { |call| call.path == Drar::Client::ME_PATH }
          .map { |call| call.headers["Authorization"]? }
        assert_equal [
          "Bearer #{old_token}",
          "Bearer #{server.access_token}",
        ], authorizations
        assert_equal 2, output.to_s.scan("user_id").size
      end
    end
  end

  def test_verbose_prints_the_configured_session_file_before_a_request
    with_session_directory do |directory|
      with_server do |server|
        path = File.join(directory, "session.json")
        env = api_env(server).merge({"DRAR_SESSION_FILE" => path})

        code, _output, error = run_persisted_cli(["requests", "list", "--verbose"], env)

        assert_equal 0, code
        assert_includes error, "Session file=#{path}"
        session_line = error.lines.index(&.ends_with?("Session file=#{path}"))
        refute_nil session_line
        request_line = error.lines.index(&.includes?("Request method="))
        refute_nil request_line
        assert session_line.not_nil! < request_line.not_nil!
      end
    end
  end

  def test_the_shell_signs_out_when_the_session_file_is_deleted_between_commands
    with_session_directory do |directory|
      with_server do |server|
        path = File.join(directory, "session.json")
        store_session(
          path,
          server.access_token,
          server.refresh_token,
          Time.utc + 1.minute,
          Drar::Fake::Server::CLIENT_ID,
        )
        env = signed_out_env(server).merge({"DRAR_SESSION_FILE" => path})
        output = IO::Memory.new
        error = IO::Memory.new
        input = SessionFileHookedInput.new("auth me\ninfo\nauth me\nexit\n", 2, -> {
          File.delete(path)
        })
        session = Drar::Session.open(env, input, error)

        code = Drar::CLI.shell(output, error, env, Drar::CLI::COMMANDS, input, session)

        assert_equal 0, code
        assert_includes output.to_s, "signed_in      no"
        assert_match "not signed in", error.to_s
        assert_includes error.to_s, "(exit 4)"
        assert_equal 1, server.calls.size
        assert_equal 1, server.calls.count { |call| call.path == Drar::Client::ME_PATH }
      end
    end
  end
end
