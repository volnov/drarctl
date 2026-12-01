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

  def test_the_default_path_is_under_the_temporary_directory
    expected = File.join(Dir.tempdir, "drarctl-#{LibC.getuid}", "session.json")

    assert_equal expected, Drar::SessionFile.default_path
  end

  def test_from_env_points_at_the_file_it_names
    file = Drar::SessionFile.from_env({"DRAR_SESSION_FILE" => "/x/y.json"})

    assert_equal "/x/y.json", file.path
    assert_nil file.passphrase
  end

  def test_from_env_takes_the_passphrase_it_names
    file = Drar::SessionFile.from_env({"DRAR_PASSPHRASE" => "secret"})

    assert_equal "secret", file.passphrase
  end

  def test_from_env_treats_a_blank_path_and_passphrase_as_unset
    file = Drar::SessionFile.from_env({"DRAR_SESSION_FILE" => "", "DRAR_PASSPHRASE" => ""})

    assert_equal Drar::SessionFile.default_path, file.path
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
end
