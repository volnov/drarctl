require "file_utils"
require "json"
require "minitest/autorun"
require "random/secure"

require "./error"
require "./session"
require "./session_file"

# :nodoc:
class SessionTest < Minitest::Test
  def test_a_new_session_holds_nothing
    session = Drar::Session.new

    assert_nil session.access_token
    assert_nil session.refresh_token
    assert_nil session.expires_at
    assert_nil session.client_id
    refute session.refreshable?
    refute session.expired?
  end

  def test_store_records_the_tokens
    session = Drar::Session.new
    before = Time.utc

    session.store("access-42", "refresh-42", 60, "client-42")

    assert_equal "access-42", session.access_token
    assert_equal "refresh-42", session.refresh_token
    assert_equal "client-42", session.client_id
    assert session.refreshable?

    expires_at = session.expires_at.not_nil!
    assert expires_at >= before + 60.seconds
    assert expires_at <= Time.utc + 60.seconds
  end

  def test_store_without_an_expiry_leaves_the_expiry_unknown
    session = Drar::Session.new(expires_at: Time.utc)
    session.store("access-42", "refresh-42")

    assert_nil session.expires_at
    refute session.expired?
  end

  def test_store_drops_blank_tokens
    session = Drar::Session.new
    session.store("", "", 60, "")

    assert_nil session.access_token
    assert_nil session.refresh_token
    assert_nil session.client_id
    refute session.refreshable?
  end

  def test_store_keeps_the_client_id_it_already_had
    session = Drar::Session.new(client_id: "client-42")
    session.store("access-42", "refresh-42")

    assert_equal "client-42", session.client_id
  end

  def test_store_without_a_refresh_token_keeps_the_previous_one
    session = Drar::Session.new(
      access_token: "old-access",
      refresh_token: "old-refresh",
      client_id: "client-42",
    )

    session.store("new-access", nil, 60)

    assert_equal "new-access", session.access_token
    assert_equal "old-refresh", session.refresh_token
    assert_equal "client-42", session.client_id
    assert session.refreshable?
  end

  def test_store_with_a_blank_refresh_token_keeps_the_previous_one
    session = Drar::Session.new(refresh_token: "old-refresh")

    session.store("new-access", "")

    assert_equal "old-refresh", session.refresh_token
  end

  def test_store_replaces_the_client_id_it_is_given_one
    session = Drar::Session.new(client_id: "old-client")
    session.store("access-42", "refresh-42", nil, "new-client")

    assert_equal "new-client", session.client_id
  end

  def test_the_access_token_is_the_one_stored
    session = Drar::Session.new(access_token: "access-42")

    assert_equal "access-42", session.access_token!
  end

  def test_a_session_without_an_access_token_refuses_to_hand_one_out
    session = Drar::Session.new

    error = assert_raises(Drar::MissingCredentialError) { session.access_token! }

    assert_match "not signed in", error.message.to_s
    assert_match "drarctl auth login", error.message.to_s
  end

  def test_the_refresh_token_is_the_one_stored
    session = Drar::Session.new(refresh_token: "refresh-42")

    assert_equal "refresh-42", session.refresh_token!
    assert session.refreshable?
  end

  def test_a_session_without_a_refresh_token_cannot_be_refreshed
    session = Drar::Session.new(access_token: "access-42")

    refute session.refreshable?
    error = assert_raises(Drar::MissingCredentialError) { session.refresh_token! }

    assert_match "cannot be refreshed", error.message.to_s
  end

  def test_an_access_token_that_expired_is_expired
    session = Drar::Session.new(expires_at: Time.utc - 1.second)

    assert session.expired?
  end

  def test_an_access_token_about_to_expire_is_expired_by_the_skew
    session = Drar::Session.new(expires_at: Time.utc + Drar::Session::SKEW - 1.second)

    assert session.expired?
  end

  def test_an_access_token_beyond_the_skew_is_not_expired
    session = Drar::Session.new(expires_at: Time.utc + Drar::Session::SKEW + 1.minute)

    refute session.expired?
  end

  def test_an_access_token_with_no_known_expiry_is_never_expired
    session = Drar::Session.new(access_token: "access-42")

    refute session.expired?
  end

  def test_clear_forgets_every_token
    session = Drar::Session.new(
      access_token: "access-42",
      refresh_token: "refresh-42",
      expires_at: Time.utc + 1.minute,
      client_id: "client-42",
    )

    session.clear

    assert_nil session.access_token
    assert_nil session.refresh_token
    assert_nil session.expires_at
    assert_nil session.client_id
    refute session.refreshable?
    refute session.expired?
  end

  def test_from_env_seeds_the_session_with_the_access_token
    session = Drar::Session.from_env({"DRAR_ACCESS_TOKEN" => "access-42"})

    assert_equal "access-42", session.access_token
    assert_nil session.refresh_token
    refute session.refreshable?
  end

  def test_from_env_with_nothing_reads_nothing
    assert_nil Drar::Session.from_env(Hash(String, String).new).access_token
  end

  def test_from_env_treats_a_blank_token_as_missing
    assert_nil Drar::Session.from_env({"DRAR_ACCESS_TOKEN" => ""}).access_token
  end

  private def with_session_directory(&)
    directory = File.join(Dir.tempdir, "drarctl-session-test-#{Process.pid}-#{Random::Secure.hex(8)}")
    Dir.mkdir_p(directory)

    begin
      yield directory
    ensure
      FileUtils.rm_rf(directory)
    end
  end

  def test_a_stored_session_is_read_by_the_next_one
    with_session_directory do |directory|
      path = File.join(directory, "session.json")
      env = {"DRAR_SESSION_FILE" => path}
      before = Time.utc

      Drar::Session.open(env).store("access-42", "refresh-42", 60, "client-42")
      session = Drar::Session.open(env)

      assert_equal "access-42", session.access_token
      assert_equal "refresh-42", session.refresh_token
      assert_equal "client-42", session.client_id
      assert session.refreshable?

      expires_at = session.expires_at.not_nil!
      assert (expires_at - (before + 60.seconds)).abs <= 1.second
    end
  end

  def test_a_missing_file_is_an_empty_session
    with_session_directory do |directory|
      path = File.join(directory, "absent.json")
      session = Drar::Session.open({"DRAR_SESSION_FILE" => path})

      assert_nil session.access_token
      assert_nil session.refresh_token
      assert_nil session.expires_at
      assert_nil session.client_id
      refute session.refreshable?
      refute File.exists?(path)
    end
  end

  def test_store_without_a_refresh_token_keeps_the_one_in_the_file
    with_session_directory do |directory|
      path = File.join(directory, "session.json")
      env = {"DRAR_SESSION_FILE" => path}

      Drar::Session.open(env).store("access-1", "refresh-1", 60, "client-1")
      session = Drar::Session.open(env)
      assert_equal "access-1", session.access_token

      session.store("access-2", nil)

      assert_equal "refresh-1", session.refresh_token
      stored = Drar::SessionFile.new(path).read.not_nil!
      assert_equal "access-2", stored["access_token"].as_s
      assert_equal "refresh-1", stored["refresh_token"].as_s
    end
  end

  def test_clear_removes_the_file
    with_session_directory do |directory|
      path = File.join(directory, "session.json")
      env = {"DRAR_SESSION_FILE" => path}
      Drar::Session.open(env).store("access-42", "refresh-42", 60)
      assert File.exists?(path)

      Drar::Session.open(env).clear

      refute File.exists?(path)
    end
  end

  def test_constructors_do_not_touch_the_file
    with_session_directory do |directory|
      path = File.join(directory, "session.json")
      Drar::Session.new(file: Drar::SessionFile.new(path, "correct horse"))
        .store("access-42", "refresh-42", 60, "client-42")
      env = {"DRAR_SESSION_FILE" => path}

      assert_nil Drar::Session.from_env(env).access_token
      assert_nil Drar::Session.new.access_token
    end
  end

  def test_a_passphrase_from_the_environment_reads_the_file
    with_session_directory do |directory|
      path = File.join(directory, "session.json")
      env = {"DRAR_SESSION_FILE" => path, "DRAR_PASSPHRASE" => "correct horse"}

      Drar::Session.open(env).store("access-42", "refresh-42", 60, "client-42")
      session = Drar::Session.open(env)

      assert_equal "access-42", session.access_token
      assert_equal "refresh-42", session.refresh_token
      assert_equal "client-42", session.client_id
    end
  end
end
