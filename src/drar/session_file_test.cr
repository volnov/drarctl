require "base64"
require "c/unistd"
require "file_utils"
require "json"
require "minitest/autorun"
require "random/secure"

require "./session"
require "./session_file"

# :nodoc:
class SessionFileTest < Minitest::Test
  private def with_session_directory(&)
    directory = File.join(Dir.tempdir, "drarctl-session-file-test-#{Process.pid}-#{Random::Secure.hex(8)}")
    Dir.mkdir_p(directory)

    begin
      yield directory
    ensure
      FileUtils.rm_rf(directory)
    end
  end

  private def write_encrypted_session(path : String, passphrase : String = "correct horse") : Nil
    Drar::Session.new(file: Drar::SessionFile.new(path, passphrase))
      .store("secret-access-token", "secret-refresh-token", 60, "client-42")
  end

  private def rewrite_envelope(path : String, &) : Nil
    envelope = JSON.parse(File.read(path)).as_h
    yield envelope
    File.write(path, envelope.to_json)
  end

  # An environment that keeps every session and key path under *directory*, so
  # a test never reads or writes the real user files.
  private def isolated_env(directory : String) : Hash(String, String)
    {
      "HOME"            => File.join(directory, "home"),
      "XDG_STATE_HOME"  => File.join(directory, "state"),
      "XDG_CONFIG_HOME" => File.join(directory, "config"),
      "TMPDIR"          => File.join(directory, "tmp"),
    }
  end

  def test_default_path_prefers_xdg_state_home
    env = {"XDG_STATE_HOME" => "/xdg/state", "HOME" => "/home/somebody"}

    assert_equal "/xdg/state/drarctl/session.json", Drar::SessionFile.default_path(env)
  end

  def test_default_path_falls_back_to_home_when_xdg_state_home_is_blank
    with_blank = {"XDG_STATE_HOME" => "", "HOME" => "/home/somebody"}
    without = {"HOME" => "/home/somebody"}

    assert_equal "/home/somebody/.local/state/drarctl/session.json", Drar::SessionFile.default_path(with_blank)
    assert_equal "/home/somebody/.local/state/drarctl/session.json", Drar::SessionFile.default_path(without)
  end

  def test_default_path_ignores_a_relative_xdg_state_home
    env = {"XDG_STATE_HOME" => "state", "HOME" => "/home/somebody"}

    assert_equal "/home/somebody/.local/state/drarctl/session.json", Drar::SessionFile.default_path(env)
  end

  def test_default_path_falls_back_to_the_temporary_directory_without_a_home
    expected = File.join(Dir.tempdir, "drarctl-#{LibC.getuid}", "session.json")

    assert_equal expected, Drar::SessionFile.default_path(Hash(String, String).new)
  end

  def test_default_key_path_prefers_xdg_config_home
    env = {"XDG_CONFIG_HOME" => "/xdg/config", "HOME" => "/home/somebody"}

    assert_equal "/xdg/config/drarctl/session.key", Drar::SessionFile.default_key_path(env)
  end

  def test_default_key_path_falls_back_to_home_when_xdg_config_home_is_blank
    with_blank = {"XDG_CONFIG_HOME" => "", "HOME" => "/home/somebody"}
    without = {"HOME" => "/home/somebody"}

    assert_equal "/home/somebody/.config/drarctl/session.key", Drar::SessionFile.default_key_path(with_blank)
    assert_equal "/home/somebody/.config/drarctl/session.key", Drar::SessionFile.default_key_path(without)
  end

  def test_default_key_path_ignores_a_relative_xdg_config_home
    env = {"XDG_CONFIG_HOME" => "config", "HOME" => "/home/somebody"}

    assert_equal "/home/somebody/.config/drarctl/session.key", Drar::SessionFile.default_key_path(env)
  end

  def test_default_key_path_falls_back_to_the_temporary_directory_without_a_home
    expected = File.join(Dir.tempdir, "drarctl-#{LibC.getuid}", "session.key")

    assert_equal expected, Drar::SessionFile.default_key_path(Hash(String, String).new)
  end

  def test_legacy_path_is_the_old_temporary_directory_path
    env = {"TMPDIR" => "/custom/tmp"}

    assert_equal "/custom/tmp/drarctl-#{LibC.getuid}/session.json", Drar::SessionFile.legacy_path(env)
  end

  def test_legacy_path_falls_back_to_the_temporary_directory
    expected = File.join(Dir.tempdir, "drarctl-#{LibC.getuid}", "session.json")

    assert_equal expected, Drar::SessionFile.legacy_path(Hash(String, String).new)
  end

  def test_from_env_points_at_the_file_it_names
    env = {"DRAR_SESSION_FILE" => "/x/y.json", "XDG_STATE_HOME" => "/xdg/state"}
    file = Drar::SessionFile.from_env(env)

    assert_equal "/x/y.json", file.path
    assert_nil file.passphrase
  end

  def test_from_env_takes_the_passphrase_it_names
    file = Drar::SessionFile.from_env({"DRAR_PASSPHRASE" => "secret"})

    assert_equal "secret", file.passphrase
  end

  def test_from_env_treats_a_blank_path_and_passphrase_as_unset
    env = {
      "DRAR_SESSION_FILE" => "",
      "DRAR_PASSPHRASE"   => "",
      "XDG_STATE_HOME"    => "/xdg/state",
    }
    file = Drar::SessionFile.from_env(env)

    assert_equal "/xdg/state/drarctl/session.json", file.path
    assert_nil file.passphrase
  end

  def test_reading_a_missing_file_is_nil
    with_session_directory do |directory|
      path = File.join(directory, "absent.json")

      assert_nil Drar::SessionFile.new(path).read
      refute File.exists?(path)
    end
  end

  def test_write_then_read_round_trips_the_payload
    with_session_directory do |directory|
      path = File.join(directory, "session.json")
      file = Drar::SessionFile.new(path)

      file.write(%({"access_token":"access-42"}))

      assert_equal "access-42", file.read.not_nil!["access_token"].as_s
    end
  end

  def test_write_creates_a_private_file_in_a_private_directory
    with_session_directory do |directory|
      path = File.join(directory, "owner", "session.json")

      Drar::Session.new(file: Drar::SessionFile.new(path))
        .store("access-42", "refresh-42", 60, "client-42")

      assert_equal File::Permissions.new(0o700), File.info(File.dirname(path)).permissions
      assert_equal File::Permissions.new(0o600), File.info(path).permissions
    end
  end

  def test_an_existing_directory_keeps_its_mode
    with_session_directory do |directory|
      shared = File.join(directory, "shared")
      Dir.mkdir_p(shared)
      File.chmod(shared, 0o755)
      path = File.join(shared, "session.json")

      Drar::Session.new(file: Drar::SessionFile.new(path))
        .store("access-42", "refresh-42", 60, "client-42")

      assert_equal File::Permissions.new(0o755), File.info(shared).permissions
      assert_equal File::Permissions.new(0o600), File.info(path).permissions
    end
  end

  def test_a_world_readable_file_is_tightened_when_read
    with_session_directory do |directory|
      path = File.join(directory, "session.json")
      File.write(path, %({"access_token":"access-42"}))
      File.chmod(path, 0o644)

      json = Drar::SessionFile.new(path).read.not_nil!

      assert_equal "access-42", json["access_token"].as_s
      assert_equal File::Permissions.new(0o600), File.info(path).permissions
    end
  end

  def test_delete_removes_the_file_and_tolerates_a_missing_one
    with_session_directory do |directory|
      path = File.join(directory, "session.json")
      file = Drar::SessionFile.new(path)
      file.write("{}")

      file.delete

      refute File.exists?(path)
      file.delete
      refute File.exists?(path)
    end
  end

  def test_an_encrypted_file_names_the_cipher_and_hides_the_token
    with_session_directory do |directory|
      path = File.join(directory, "session.json")
      file = Drar::SessionFile.new(path, "correct horse")
      Drar::Session.new(file: file).store("secret-access-token", "secret-refresh-token", 60, "client-42")

      text = File.read(path)
      envelope = JSON.parse(text)

      assert_equal 1, envelope["drarctl_session"].as_i
      assert_equal "aes-256-gcm", envelope["cipher"].as_s
      refute_includes text, "secret-access-token"
      refute_includes text, "secret-refresh-token"
    end
  end

  def test_a_passphrase_reads_back_the_stored_tokens
    with_session_directory do |directory|
      path = File.join(directory, "session.json")
      Drar::Session.new(file: Drar::SessionFile.new(path, "correct horse"))
        .store("access-42", "refresh-42", 60, "client-42")

      json = Drar::SessionFile.new(path, "correct horse").read.not_nil!

      assert_equal "access-42", json["access_token"].as_s
      assert_equal "refresh-42", json["refresh_token"].as_s
      assert_equal "client-42", json["client_id"].as_s
    end
  end

  def test_a_wrong_passphrase_is_refused_and_the_token_is_not_dropped
    with_session_directory do |directory|
      path = File.join(directory, "session.json")
      Drar::Session.new(file: Drar::SessionFile.new(path, "correct horse"))
        .store("access-42", "refresh-42", 60, "client-42")

      error = assert_raises(Drar::Error) do
        Drar::Session.open({
          "DRAR_SESSION_FILE" => path,
          "DRAR_PASSPHRASE"   => "wrong horse",
        }).access_token
      end

      assert_includes error.message.to_s, path
      assert_match "passphrase is wrong", error.message.to_s

      readable = Drar::SessionFile.new(path, "correct horse").read.not_nil!
      assert_equal "access-42", readable["access_token"].as_s
      assert_equal "refresh-42", readable["refresh_token"].as_s
    end
  end

  def test_an_encrypted_file_without_a_passphrase_names_the_variable
    with_session_directory do |directory|
      path = File.join(directory, "session.json")
      Drar::Session.new(file: Drar::SessionFile.new(path, "correct horse"))
        .store("access-42", "refresh-42", 60, "client-42")

      error = assert_raises(Drar::Error) { Drar::SessionFile.new(path).read }

      assert_includes error.message.to_s, path
      assert_match "encrypted", error.message.to_s
      assert_includes error.message.to_s, "DRAR_PASSPHRASE"
    end
  end

  def test_a_corrupt_file_names_the_path
    with_session_directory do |directory|
      path = File.join(directory, "session.json")
      File.write(path, "{not json")

      error = assert_raises(Drar::Error) { Drar::SessionFile.new(path).read }

      assert_includes error.message.to_s, path
      assert_match "not readable", error.message.to_s
    end
  end

  def test_a_file_whose_root_is_not_an_object_is_not_readable
    with_session_directory do |directory|
      path = File.join(directory, "session.json")

      ["[1,2,3]", %("text"), "null"].each do |payload|
        File.write(path, payload)

        error = assert_raises(Drar::Error) { Drar::SessionFile.new(path).read }

        assert_includes error.message.to_s, path, "for #{payload}"
        assert_match "not readable", error.message.to_s
      end
    end
  end

  def test_a_symlinked_session_file_is_refused
    with_session_directory do |directory|
      target = File.join(directory, "target.json")
      path = File.join(directory, "session.json")
      File.write(target, %({"access_token":"access-42"}))
      File.symlink(target, path)

      error = assert_raises(Drar::Error) { Drar::SessionFile.new(path).read }

      assert_includes error.message.to_s, path
      assert_match "is not yours", error.message.to_s
    end
  end

  def test_ask_passphrase_without_a_terminal_keeps_the_file_plain
    with_session_directory do |directory|
      path = File.join(directory, "session.json")
      file = Drar::SessionFile.new(path)

      file.ask_passphrase
      file.write(%({"access_token":"access-42"}))

      assert_nil file.passphrase
      assert_nil JSON.parse(File.read(path))["drarctl_session"]?
    end
  end

  def test_an_envelope_with_another_cipher_is_refused
    with_session_directory do |directory|
      path = File.join(directory, "session.json")
      write_encrypted_session(path)
      rewrite_envelope(path) { |envelope| envelope["cipher"] = JSON::Any.new("chacha20-poly1305") }

      error = assert_raises(Drar::Error) { Drar::SessionFile.new(path, "correct horse").read }

      assert_match "written by another drarctl", error.message.to_s
      refute_includes error.message.to_s, "passphrase is wrong"
    end
  end

  def test_an_envelope_with_another_kdf_is_refused
    with_session_directory do |directory|
      path = File.join(directory, "session.json")
      write_encrypted_session(path)
      rewrite_envelope(path) { |envelope| envelope["kdf"] = JSON::Any.new("scrypt") }

      error = assert_raises(Drar::Error) { Drar::SessionFile.new(path, "correct horse").read }

      assert_match "written by another drarctl", error.message.to_s
      refute_includes error.message.to_s, "passphrase is wrong"
    end
  end

  def test_an_envelope_from_another_version_is_refused
    with_session_directory do |directory|
      path = File.join(directory, "session.json")
      write_encrypted_session(path)
      rewrite_envelope(path) { |envelope| envelope["drarctl_session"] = JSON::Any.new(99_i64) }

      error = assert_raises(Drar::Error) { Drar::SessionFile.new(path, "correct horse").read }

      assert_match "written by another drarctl", error.message.to_s
      refute_includes error.message.to_s, "passphrase is wrong"
    end
  end

  def test_an_envelope_version_beyond_int32_is_refused
    with_session_directory do |directory|
      path = File.join(directory, "session.json")
      write_encrypted_session(path)
      rewrite_envelope(path) { |envelope| envelope["drarctl_session"] = JSON::Any.new(4_000_000_000_i64) }

      error = assert_raises(Drar::Error) { Drar::SessionFile.new(path, "correct horse").read }

      assert_match "written by another drarctl", error.message.to_s
      refute_includes error.message.to_s, "passphrase is wrong"
    end
  end

  def test_an_envelope_claiming_enormous_iterations_does_not_hang
    with_session_directory do |directory|
      path = File.join(directory, "session.json")
      write_encrypted_session(path)
      rewrite_envelope(path) do |envelope|
        envelope["iterations"] = JSON::Any.new(4_000_000_000_i64)
      end

      started = Time.instant
      error = assert_raises(Drar::Error) { Drar::SessionFile.new(path, "correct horse").read }
      elapsed = Time.instant - started

      assert_match "passphrase is wrong", error.message.to_s
      assert elapsed < 10.seconds
    end
  end

  def test_from_env_exposes_the_paths_it_uses
    with_session_directory do |directory|
      env = isolated_env(directory)

      file = Drar::SessionFile.from_env(env)

      assert_equal File.join(directory, "state", "drarctl", "session.json"), file.path
      assert_equal File.join(directory, "config", "drarctl", "session.key"), file.key_path
      assert_equal File.join(directory, "tmp", "drarctl-#{LibC.getuid}", "session.json"), file.legacy_path
    end
  end

  def test_the_constructor_takes_a_key_and_the_paths
    with_session_directory do |directory|
      path = File.join(directory, "session.json")
      key_path = File.join(directory, "session.key")
      legacy = File.join(directory, "legacy.json")
      key = Random::Secure.random_bytes(32)
      file = Drar::SessionFile.new(path, key: key, key_path: key_path, legacy_path: legacy)

      Drar::Session.new(file: file).store("access-42", "refresh-42", 60, "client-42")

      assert_equal key_path, file.key_path
      assert_equal legacy, file.legacy_path
      assert_equal "access-42", Drar::SessionFile.new(path, key: key).read.not_nil!["access_token"].as_s
    end
  end

  def test_a_session_only_at_the_legacy_path_is_read_and_migrated_on_write
    with_session_directory do |directory|
      env = isolated_env(directory)
      legacy = Drar::SessionFile.legacy_path(env)
      current = Drar::SessionFile.default_path(env)
      Drar::SessionFile.new(legacy).write(JSON.build do |json|
        json.object do
          json.field "access_token", "legacy-access"
          json.field "refresh_token", "legacy-refresh"
          json.field "expires_at", "2030-01-02T03:04:05Z"
          json.field "client_id", "legacy-client"
        end
      end)

      session = Drar::Session.open(env)

      assert_equal "legacy-access", session.access_token
      assert_equal "legacy-refresh", session.refresh_token
      assert_equal "legacy-client", session.client_id
      assert_equal Time.utc(2030, 1, 2, 3, 4, 5), session.expires_at

      session.store("migrated-access", "migrated-refresh", 60, "migrated-client")

      refute File.exists?(legacy)
      assert File.exists?(current)
      reopened = Drar::Session.open(env)
      assert_equal "migrated-access", reopened.access_token
      assert_equal "migrated-refresh", reopened.refresh_token
    end
  end

  def test_the_new_path_wins_over_the_legacy_path
    with_session_directory do |directory|
      env = isolated_env(directory)
      legacy = Drar::SessionFile.legacy_path(env)
      current = Drar::SessionFile.default_path(env)
      Drar::SessionFile.new(legacy).write(%({"access_token":"legacy-access"}))
      Drar::SessionFile.new(current).write(%({"access_token":"current-access"}))

      assert_equal "current-access", Drar::Session.open(env).access_token
    end
  end

  def test_delete_removes_the_new_file_and_the_legacy_file
    with_session_directory do |directory|
      env = isolated_env(directory)
      legacy = Drar::SessionFile.legacy_path(env)
      current = Drar::SessionFile.default_path(env)
      Drar::SessionFile.new(legacy).write("{}")
      Drar::SessionFile.new(current).write("{}")

      Drar::SessionFile.from_env(env).delete

      refute File.exists?(current)
      refute File.exists?(legacy)
    end
  end

  def test_delete_with_an_explicit_path_still_removes_the_legacy_file
    with_session_directory do |directory|
      env = isolated_env(directory)
      legacy = Drar::SessionFile.legacy_path(env)
      explicit = File.join(directory, "explicit", "session.json")
      env = env.merge({"DRAR_SESSION_FILE" => explicit})
      Drar::SessionFile.new(legacy).write("{}")
      Drar::SessionFile.new(explicit).write("{}")

      Drar::SessionFile.from_env(env).delete

      refute File.exists?(explicit)
      refute File.exists?(legacy)
    end
  end

  def test_a_missing_file_is_an_empty_session_that_creates_nothing
    with_session_directory do |directory|
      env = isolated_env(directory)

      session = Drar::Session.open(env)

      assert_nil session.access_token
      assert_nil session.refresh_token
      refute File.exists?(Drar::SessionFile.default_path(env))
      refute File.exists?(Drar::SessionFile.legacy_path(env))
      refute File.exists?(Drar::SessionFile.default_key_path(env))
    end
  end

  def test_a_legacy_encrypted_file_without_a_passphrase_names_the_file_and_is_kept
    with_session_directory do |directory|
      env = isolated_env(directory)
      legacy = Drar::SessionFile.legacy_path(env)
      Drar::SessionFile.new(legacy, "correct horse").write(%({"access_token":"legacy-access"}))

      error = assert_raises(Drar::Error) { Drar::Session.open(env).access_token }

      assert_includes error.message.to_s, legacy
      assert_match "encrypted", error.message.to_s
      assert_includes error.message.to_s, "DRAR_PASSPHRASE"
      assert File.exists?(legacy)
      refute File.exists?(Drar::SessionFile.default_path(env))
    end
  end

  def test_the_default_path_is_encrypted_with_a_generated_key
    with_session_directory do |directory|
      env = isolated_env(directory)
      path = Drar::SessionFile.default_path(env)
      key_path = Drar::SessionFile.default_key_path(env)

      Drar::Session.open(env).store("secret-access-token", "secret-refresh-token", 60, "client-42")

      text = File.read(path)
      assert_equal 1, JSON.parse(text)["drarctl_session"].as_i
      refute_includes text, "secret-access-token"
      refute_includes text, "secret-refresh-token"

      assert File.exists?(key_path)
      assert_equal File::Permissions.new(0o600), File.info(key_path).permissions
      assert_equal File::Permissions.new(0o700), File.info(File.dirname(key_path)).permissions

      reopened = Drar::Session.open(env)
      assert_equal "secret-access-token", reopened.access_token
      assert_equal "secret-refresh-token", reopened.refresh_token
    end
  end

  def test_an_explicit_session_path_stays_plain_without_a_key_or_a_passphrase
    with_session_directory do |directory|
      path = File.join(directory, "session.json")
      env = {"DRAR_SESSION_FILE" => path}

      Drar::Session.open(env).store("plain-access", "plain-refresh", 60, "client-42")

      text = File.read(path)
      stored = JSON.parse(text)
      assert_equal "plain-access", stored["access_token"].as_s
      assert_equal "plain-refresh", stored["refresh_token"].as_s
      assert_nil stored["drarctl_session"]?
    end
  end

  def test_a_base64_key_encrypts_an_explicit_path_and_round_trips
    with_session_directory do |directory|
      path = File.join(directory, "session.json")
      key = Base64.strict_encode(Random::Secure.random_bytes(32))
      env = {"DRAR_SESSION_FILE" => path, "DRAR_SESSION_KEY" => key}

      Drar::Session.open(env).store("key-access", "key-refresh", 60, "client-42")

      text = File.read(path)
      assert_equal 1, JSON.parse(text)["drarctl_session"].as_i
      refute_includes text, "key-access"
      refute_includes text, "key-refresh"

      reopened = Drar::Session.open(env)
      assert_equal "key-access", reopened.access_token
      assert_equal "key-refresh", reopened.refresh_token
    end
  end

  def test_another_key_is_a_clear_error_not_a_signed_out_session
    with_session_directory do |directory|
      path = File.join(directory, "session.json")
      env = {
        "DRAR_SESSION_FILE" => path,
        "DRAR_SESSION_KEY"  => Base64.strict_encode(Random::Secure.random_bytes(32)),
      }
      Drar::Session.open(env).store("key-access", "key-refresh", 60, "client-42")
      other = env.merge({"DRAR_SESSION_KEY" => Base64.strict_encode(Random::Secure.random_bytes(32))})

      error = assert_raises(Drar::Error) { Drar::Session.open(other).access_token }

      assert_includes error.message.to_s, path
      assert_match /key|could not be decrypted/i, error.message.to_s
      refute_match /not signed in/i, error.message.to_s
      refute error.is_a?(Drar::MissingCredentialError)
      assert File.exists?(path)
    end
  end

  def test_a_key_file_is_created_on_first_write_and_round_trips
    with_session_directory do |directory|
      path = File.join(directory, "session.json")
      key_path = File.join(directory, "config", "drarctl", "session.key")
      env = {"DRAR_SESSION_FILE" => path, "DRAR_SESSION_KEY_FILE" => key_path}

      Drar::Session.open(env).store("file-key-access", "file-key-refresh", 60, "client-42")

      assert File.exists?(key_path)
      assert_equal File::Permissions.new(0o600), File.info(key_path).permissions

      reopened = Drar::Session.open(env)
      assert_equal "file-key-access", reopened.access_token
      assert_equal "file-key-refresh", reopened.refresh_token
    end
  end

  def test_a_missing_key_file_names_the_key_path
    with_session_directory do |directory|
      path = File.join(directory, "session.json")
      key_path = File.join(directory, "config", "drarctl", "session.key")
      env = {"DRAR_SESSION_FILE" => path, "DRAR_SESSION_KEY_FILE" => key_path}
      Drar::Session.open(env).store("key-access", "key-refresh", 60, "client-42")
      File.delete(key_path)

      error = assert_raises(Drar::Error) { Drar::Session.open(env).access_token }

      assert_includes error.message.to_s, key_path
      refute_match /could not be decrypted/i, error.message.to_s
      refute_match /not signed in/i, error.message.to_s
      assert File.exists?(path)
    end
  end

  def test_a_corrupt_key_file_is_a_clear_error
    with_session_directory do |directory|
      path = File.join(directory, "session.json")
      key_path = File.join(directory, "config", "drarctl", "session.key")
      env = {"DRAR_SESSION_FILE" => path, "DRAR_SESSION_KEY_FILE" => key_path}
      Drar::Session.open(env).store("key-access", "key-refresh", 60, "client-42")
      truncated = Base64.strict_encode(Random::Secure.random_bytes(32))[0, 10]

      ["not-a-key", truncated].each do |payload|
        File.write(key_path, payload)

        error = assert_raises(Drar::Error) { Drar::Session.open(env).access_token }

        assert_includes error.message.to_s, key_path, "for #{payload.inspect}"
        refute_match /could not be decrypted/i, error.message.to_s
        refute_match /not signed in/i, error.message.to_s
        assert File.exists?(path)
      end
    end
  end

  def test_a_world_readable_key_file_is_tightened_when_read
    with_session_directory do |directory|
      path = File.join(directory, "session.json")
      key_path = File.join(directory, "config", "drarctl", "session.key")
      env = {"DRAR_SESSION_FILE" => path, "DRAR_SESSION_KEY_FILE" => key_path}
      Drar::Session.open(env).store("key-access", "key-refresh", 60, "client-42")
      File.chmod(key_path, 0o644)

      assert_equal "key-access", Drar::Session.open(env).access_token
      assert_equal File::Permissions.new(0o600), File.info(key_path).permissions
    end
  end

  def test_an_invalid_session_key_is_a_clear_error_and_writes_nothing
    with_session_directory do |directory|
      path = File.join(directory, "session.json")
      env = {"DRAR_SESSION_FILE" => path, "DRAR_SESSION_KEY" => "not-a-key"}

      error = assert_raises(Drar::Error) do
        Drar::Session.open(env).store("a", "r", 60)
      end

      assert_includes error.message.to_s, "DRAR_SESSION_KEY"
      refute File.exists?(path)
    end
  end

  def test_from_env_does_not_decode_the_session_key
    with_session_directory do |directory|
      path = File.join(directory, "session.json")
      env = {"DRAR_SESSION_FILE" => path, "DRAR_SESSION_KEY" => "not-a-key"}

      assert_equal path, Drar::SessionFile.from_env(env).path
    end
  end

  def test_the_session_key_wins_over_the_key_file
    with_session_directory do |directory|
      path = File.join(directory, "session.json")
      key_path = File.join(directory, "config", "drarctl", "session.key")
      Dir.mkdir_p(File.dirname(key_path))
      env_key = Base64.strict_encode(Random::Secure.random_bytes(32))
      file_key = Base64.strict_encode(Random::Secure.random_bytes(32))
      File.write(key_path, file_key)
      with_key = {"DRAR_SESSION_FILE" => path, "DRAR_SESSION_KEY" => env_key}
      with_key_file = {"DRAR_SESSION_FILE" => path, "DRAR_SESSION_KEY_FILE" => key_path}

      Drar::Session.open(with_key.merge(with_key_file))
        .store("key-access", "key-refresh", 60, "client-42")

      reopened = Drar::Session.open(with_key)
      assert_equal "key-access", reopened.access_token
      assert_equal "key-refresh", reopened.refresh_token

      error = assert_raises(Drar::Error) { Drar::Session.open(with_key_file).access_token }

      refute_match /not signed in/i, error.message.to_s
    end
  end
end
