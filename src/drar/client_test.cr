require "file_utils"
require "http/client"
require "json"
require "log"
require "minitest/autorun"
require "random/secure"

require "../drar"
require "./fake"
require "./fake/tls_server"

Log.setup(:none)

# :nodoc:
class ClientTest < Minitest::Test
  def device_code_flow(server : Drar::Fake::Server) : Drar::DeviceCode
    server.client.start_device_flow(Drar::Fake::Server::CLIENT_ID, Drar::DEFAULT_SCOPE)
  end

  private def with_session_directory(&)
    directory = File.join(Dir.tempdir, "drarctl-client-session-test-#{Process.pid}-#{Random::Secure.hex(8)}")
    Dir.mkdir_p(directory)

    begin
      yield directory
    ensure
      FileUtils.rm_rf(directory)
    end
  end

  def test_start_device_flow_reads_the_code_and_the_link
    Drar::Fake::Server.run do |server|
      device = device_code_flow(server)
      complete = "https://app.drukarmy.org.ua/profile/devices?user_code=#{Drar::Fake::Server::USER_CODE}"

      assert_equal Drar::Fake::Server::DEVICE_CODE, device.device_code
      assert_equal Drar::Fake::Server::USER_CODE, device.user_code
      assert_equal "https://app.drukarmy.org.ua/profile/devices", device.verification_uri
      assert_equal complete, device.verification_uri_complete
      assert_equal complete, device.complete_link
      assert_equal 900, device.expires_in
      assert_equal 0, device.interval
      assert_equal "Open the link and confirm the code", device.message
    end
  end

  def test_start_device_flow_asks_with_the_client_id_and_the_scope
    Drar::Fake::Server.run do |server|
      device_code_flow(server)

      call = server.calls.last
      assert_equal "POST", call.method
      assert_equal Drar::Client::DEVICE_CODE_PATH, call.path
      assert_equal Drar::Fake::Server::CLIENT_ID, call.form["client_id"]
      assert_equal Drar::DEFAULT_SCOPE, call.form["scope"]
    end
  end

  def test_poll_token_waits_while_the_user_has_not_approved
    Drar::Fake::Server.run do |server|
      server.pending_polls = 1

      error = assert_raises(Drar::OAuthError) do
        server.client.poll_token(Drar::Fake::Server::DEVICE_CODE, Drar::Fake::Server::CLIENT_ID)
      end

      assert_equal "authorization_pending", error.code
      assert_equal "waiting", error.description
      assert_equal 0, server.pending_polls

      tokens = server.client.poll_token(Drar::Fake::Server::DEVICE_CODE, Drar::Fake::Server::CLIENT_ID)

      assert_equal server.access_token, tokens.access_token
      assert_equal server.refresh_token, tokens.refresh_token
      assert_equal "Bearer", tokens.token_type
      assert_equal 900, tokens.expires_in
    end
  end

  def test_poll_token_backs_off_when_the_api_asks_it_to
    Drar::Fake::Server.run do |server|
      server.slow_down_polls = 2

      2.times do
        error = assert_raises(Drar::OAuthError) do
          server.client.poll_token(Drar::Fake::Server::DEVICE_CODE, Drar::Fake::Server::CLIENT_ID)
        end

        assert_equal "slow_down", error.code
      end

      tokens = server.client.poll_token(Drar::Fake::Server::DEVICE_CODE, Drar::Fake::Server::CLIENT_ID)

      assert_equal server.access_token, tokens.access_token
    end
  end

  def test_poll_token_reports_a_denied_sign_in
    Drar::Fake::Server.run do |server|
      server.deny = true

      error = assert_raises(Drar::OAuthError) do
        server.client.poll_token(Drar::Fake::Server::DEVICE_CODE, Drar::Fake::Server::CLIENT_ID)
      end

      assert_equal "access_denied", error.code
      assert_equal "the user denied the request", error.description
    end
  end

  def test_poll_token_reports_an_expired_code
    Drar::Fake::Server.run do |server|
      server.expired = true

      error = assert_raises(Drar::OAuthError) do
        server.client.poll_token(Drar::Fake::Server::DEVICE_CODE, Drar::Fake::Server::CLIENT_ID)
      end

      assert_equal "expired_token", error.code
    end
  end

  def test_poll_token_reports_a_code_the_api_does_not_know
    Drar::Fake::Server.run do |server|
      error = assert_raises(Drar::OAuthError) do
        server.client.poll_token("not-a-device-code", Drar::Fake::Server::CLIENT_ID)
      end

      assert_equal "invalid_grant", error.code
    end
  end

  def test_refresh_trades_the_refresh_token_for_new_tokens
    Drar::Fake::Server.run do |server|
      original_refresh = server.refresh_token
      session = Drar::Session.new(
        access_token: "stale-access",
        refresh_token: original_refresh,
        client_id: Drar::Fake::Server::CLIENT_ID,
      )
      client = Drar::Client.new(server.api_url, session)

      client.refresh!

      assert_equal server.access_token, session.access_token
      refute_equal "stale-access", session.access_token
      assert_equal "#{original_refresh}-next", session.refresh_token
      assert_equal Drar::Fake::Server::CLIENT_ID, session.client_id
    end
  end

  def test_a_refused_refresh_keeps_the_session
    Drar::Fake::Server.run do |server|
      session = Drar::Session.new(
        access_token: "stale-access",
        refresh_token: "not-the-refresh-token",
        client_id: Drar::Fake::Server::CLIENT_ID,
      )
      client = Drar::Client.new(server.api_url, session)

      error = assert_raises(Drar::MissingCredentialError) { client.refresh! }

      assert_match "the API refused the refresh token", error.message.to_s
      assert_equal "stale-access", session.access_token
      assert_equal "not-the-refresh-token", session.refresh_token
      assert_equal Drar::Fake::Server::CLIENT_ID, session.client_id
      assert session.refreshable?
      assert_equal 1, server.calls.count { |call| call.path == Drar::Client::TOKEN_PATH }
    end
  end

  def test_a_refused_request_is_retried_once_with_a_fresh_token
    Drar::Fake::Server.run do |server|
      stale = server.access_token
      server.rotate_access_token!
      session = Drar::Session.new(
        access_token: stale,
        refresh_token: server.refresh_token,
        client_id: Drar::Fake::Server::CLIENT_ID,
      )
      client = Drar::Client.new(server.api_url, session)

      me = client.me

      assert_equal 1, me["user_id"].as_i
      assert_equal server.access_token, session.access_token
      assert_equal 1, server.calls.count { |call| call.path == Drar::Client::TOKEN_PATH }
      assert_equal 2, server.calls.count { |call| call.path == Drar::Client::ME_PATH }
    end
  end

  def test_an_expired_token_is_refreshed_before_the_request
    Drar::Fake::Server.run do |server|
      session = Drar::Session.new(
        access_token: "stale-access",
        refresh_token: server.refresh_token,
        expires_at: Time.utc - 1.second,
        client_id: Drar::Fake::Server::CLIENT_ID,
      )
      client = Drar::Client.new(server.api_url, session)

      me = client.me

      assert_equal 1, me["user_id"].as_i
      assert_equal server.access_token, session.access_token
      assert_equal 1, server.calls.count { |call| call.path == Drar::Client::TOKEN_PATH }
      assert_equal 1, server.calls.count { |call| call.path == Drar::Client::ME_PATH }
    end
  end

  def test_a_session_with_only_a_refresh_token_refreshes_before_the_request
    Drar::Fake::Server.run do |server|
      session = Drar::Session.new(
        refresh_token: server.refresh_token,
        client_id: Drar::Fake::Server::CLIENT_ID,
      )
      client = Drar::Client.new(server.api_url, session)

      me = client.me

      assert_equal 1, me["user_id"].as_i
      assert_equal server.access_token, session.access_token
      assert_equal [Drar::Client::TOKEN_PATH, Drar::Client::ME_PATH], server.calls.map(&.path)
    end
  end

  def test_a_refused_request_on_a_valid_token_is_not_refreshed
    Drar::Fake::Server.run do |server|
      session = Drar::Session.new(
        access_token: "stale-access",
        refresh_token: server.refresh_token,
        expires_at: Time.utc + 1.minute,
        client_id: Drar::Fake::Server::CLIENT_ID,
      )
      client = Drar::Client.new(server.api_url, session)

      assert_raises(Drar::UnauthorizedError) { client.me }

      assert_equal 0, server.calls.count { |call| call.path == Drar::Client::TOKEN_PATH }
    end
  end

  def test_refresh_without_a_refresh_token_is_a_missing_credential
    Drar::Fake::Server.run do |server|
      session = Drar::Session.new(access_token: server.access_token)
      client = Drar::Client.new(server.api_url, session)

      error = assert_raises(Drar::MissingCredentialError) { client.refresh! }

      assert_match "the session cannot be refreshed", error.message.to_s
      assert_match "drarctl auth login", error.message.to_s
      assert_equal server.access_token, session.access_token
      assert_empty server.calls
    end
  end

  def test_an_expired_token_without_a_refresh_token_is_not_sent
    Drar::Fake::Server.run do |server|
      session = Drar::Session.new(
        access_token: "expired-access",
        expires_at: Time.utc - 1.minute,
      )
      client = Drar::Client.new(server.api_url, session)

      error = assert_raises(Drar::MissingCredentialError) { client.me }

      assert_match /expired/i, error.message.to_s
      assert_match "drarctl auth login", error.message.to_s
      assert_empty server.calls
    end
  end

  def test_refresh_against_an_unreachable_api_keeps_the_session
    with_session_directory do |directory|
      path = File.join(directory, "session.json")
      env = {"DRAR_SESSION_FILE" => path}
      Drar::Session.open(env).store("stale-access", "refresh-42", 60, "client-42")
      session = Drar::Session.open(env)
      client = Drar::Client.new("http://127.0.0.1:1", session)

      error = assert_raises(Drar::MissingCredentialError) { client.refresh! }

      assert_match "drarctl auth login", error.message.to_s
      assert_equal "stale-access", session.access_token
      assert_equal "refresh-42", session.refresh_token
      assert_equal "client-42", session.client_id
      assert session.refreshable?

      saved = Drar::SessionFile.new(path).read.not_nil!
      assert_equal "stale-access", saved["access_token"].as_s
      assert_equal "refresh-42", saved["refresh_token"].as_s
      assert_equal "client-42", saved["client_id"].as_s
      assert File.exists?(path)
    end
  end

  def test_a_token_endpoint_server_error_keeps_the_refresh_token
    Drar::Fake::Server.run do |server|
      refresh = server.refresh_token
      session = Drar::Session.new(
        access_token: server.access_token,
        refresh_token: refresh,
        client_id: Drar::Fake::Server::CLIENT_ID,
      )
      server.token_failure = HTTP::Status::INTERNAL_SERVER_ERROR
      server.token_failure_body = %({"success":false,"error":{"code":"server_error","message":"boom"}})
      client = Drar::Client.new(server.api_url, session)

      error = assert_raises(Drar::MissingCredentialError) { client.refresh! }

      assert_match /failed to refresh/, error.message.to_s
      assert_match "drarctl auth login", error.message.to_s
      assert_equal refresh, session.refresh_token
      assert session.refreshable?
    end
  end

  def test_logout_against_an_unreachable_api_forgets_the_tokens
    session = Drar::Session.new(
      access_token: "access-42",
      refresh_token: "refresh-42",
      client_id: Drar::Fake::Server::CLIENT_ID,
    )
    client = Drar::Client.new("http://127.0.0.1:1", session)

    client.logout!

    assert_nil session.access_token
    assert_nil session.refresh_token
    assert_nil session.client_id
  end

  def test_me_reads_the_signed_in_account
    Drar::Fake::Server.run do |server|
      me = server.client.me

      assert_equal 1, me["user_id"].as_i
      assert_equal 2, me["connection_id"].as_i
      assert_equal Drar::Fake::Server::CLIENT_ID, me["client_id"].as_s
      assert_equal "user read:requests", me["scope"].as_s
      assert_equal "2026-11-30T23:00:00Z", me["expires_at"].as_s
    end
  end

  def test_an_insecure_client_reaches_a_self_signed_https_server
    Drar::Fake::TLSServer.run do |server|
      session = Drar::Session.new(access_token: "access-token")
      client = Drar::Client.new(server.api_url, session, insecure: true)

      me = client.me

      assert_equal 1, me["user_id"].as_i
      assert_equal Drar::Fake::Server::CLIENT_ID, me["client_id"].as_s
      assert_equal Drar::Client::ME_PATH, server.calls.last.path
    end
  end

  def test_a_client_verifies_the_certificate_of_an_https_server_by_default
    Drar::Fake::TLSServer.run do |server|
      session = Drar::Session.new(access_token: "access-token")
      client = Drar::Client.new(server.api_url, session)

      error = assert_raises(Drar::NetworkError) { client.me }

      assert_match "certificate", error.message.to_s
      assert_empty server.calls
    end
  end

  def test_an_insecure_client_still_uses_plain_http_for_an_http_url
    Drar::Fake::Server.run do |server|
      session = Drar::Session.new(access_token: server.access_token)
      client = Drar::Client.new(server.api_url, session, insecure: true)

      me = client.me

      assert_equal 1, me["user_id"].as_i
      assert_equal Drar::Client::ME_PATH, server.calls.last.path
    end
  end

  def test_me_sends_the_default_user_agent
    Drar::Fake::Server.run do |server|
      server.client.me

      assert_equal Drar.user_agent, server.calls.last.headers["User-Agent"]?
    end
  end

  def test_a_client_can_override_the_user_agent
    Drar::Fake::Server.run do |server|
      client = Drar::Client.new(server.api_url, Drar::Session.new(access_token: server.access_token), "custom-agent/9")

      client.me

      assert_equal "custom-agent/9", server.calls.last.headers["User-Agent"]?
    end
  end

  def test_a_request_accepts_json_and_authorizes
    Drar::Fake::Server.run do |server|
      server.client.me

      headers = server.calls.last.headers
      assert_equal "application/json", headers["Accept"]?
      assert_equal "Bearer #{server.access_token}", headers["Authorization"]?
    end
  end

  def test_requests_reads_one_page
    Drar::Fake::Server.run do |server|
      page = server.client.requests(1, 1)

      assert_equal 1, page.page
      assert_equal 1, page.records.size
      assert_equal 2, page.total_count
      assert_equal 2, page.total_pages
      assert_equal "Tourniquet", page.records.first["product"]["name_uk"].as_s
      assert_equal "page=1&per_page=1", server.calls.last.query
    end
  end

  def test_request_reads_one_record
    Drar::Fake::Server.run do |server|
      record = server.client.request(2)

      assert_equal 2, record["id"].as_i
      assert_equal "reserved", record["state"].as_s
      assert_equal "#{Drar::Client::REQUESTS_PATH}/2", server.calls.last.path
    end
  end

  def test_fulfillment_requests_reads_one_page
    Drar::Fake::Server.run do |server|
      page = server.client.fulfillment_requests

      assert_equal 1, page.total_count
      assert_equal 10, page.records.first["id"].as_i
      assert_equal "approved", page.records.first["state"].as_s
    end
  end

  def test_fulfillment_request_reads_one_record
    Drar::Fake::Server.run do |server|
      record = server.client.fulfillment_request(10)

      assert_equal 10, record["id"].as_i
      assert_equal 4, record["reserved"].as_i
    end
  end

  def test_fulfillment_reports_reads_one_page
    Drar::Fake::Server.run do |server|
      page = server.client.fulfillment_reports

      assert_equal 1, page.total_count
      assert_equal 20, page.records.first["id"].as_i
      assert_equal "20450000000000", page.records.first["ttn"].as_s
    end
  end

  def test_fulfillment_report_reads_one_record
    Drar::Fake::Server.run do |server|
      record = server.client.fulfillment_report(20)

      assert_equal 20, record["id"].as_i
      assert_equal "np", record["shipping_method"].as_s
    end
  end

  def test_logout_revokes_the_token_and_clears_the_session
    Drar::Fake::Server.run do |server|
      session = Drar::Session.new(access_token: server.access_token)
      client = Drar::Client.new(server.api_url, session)

      client.logout!

      assert_nil session.access_token
      assert_nil session.refresh_token

      revokes = server.calls.select { |call| call.path == Drar::Client::REVOKE_PATH }
      assert_equal 1, revokes.size
      assert_equal server.access_token, revokes.first.form["token"]
    end
  end

  def test_logout_without_a_token_revokes_nothing
    Drar::Fake::Server.run do |server|
      client = Drar::Client.new(server.api_url, Drar::Session.new)

      client.logout!

      assert_empty server.calls
    end
  end

  def test_page_parses_the_grape_envelope
    page = Drar::Page.parse(
      %({"results":[{"id":1},{"id":2}],"total_count":7,"total_pages":3}),
      page: 2,
      per_page: 2,
    )

    assert_equal 2, page.records.size
    assert_equal 7, page.total_count
    assert_equal 3, page.total_pages
    assert_equal 2, page.page
    assert_equal 1, page.records.first["id"].as_i
  end

  def test_page_parses_the_data_and_meta_envelope
    page = Drar::Page.parse(
      %({"data":[{"id":1},{"id":2}],"meta":{"total_count":5,"total_pages":2}}),
      per_page: 2,
    )

    assert_equal 2, page.records.size
    assert_equal 5, page.total_count
    assert_equal 2, page.total_pages
    assert_equal 1, page.page
  end

  def test_page_parses_a_bare_array
    page = Drar::Page.parse(%([{"id":1},{"id":2},{"id":3}]), per_page: 2)

    assert_equal 3, page.records.size
    assert_equal 3, page.total_count
    assert_equal 2, page.total_pages
    assert_equal 1, page.page
    assert_equal 1, page.records.first["id"].as_i

    defaulted = Drar::Page.parse(%([{"id":1},{"id":2},{"id":3}]))

    assert_equal 3, defaulted.total_count
    assert_equal 1, defaulted.total_pages
  end

  def test_page_of_an_empty_bare_array_has_no_pages
    page = Drar::Page.parse(%([]))

    assert_empty page.records
    assert_equal 0, page.total_count
    assert_equal 0, page.total_pages
  end

  def test_page_reads_string_totals_from_meta
    page = Drar::Page.parse(
      %({"meta":{"total_count":"5","total_pages":"2"},"data":[{"id":1},{"id":2}]}),
    )

    assert_equal 2, page.records.size
    assert_equal 5, page.total_count
    assert_equal 2, page.total_pages
  end

  def test_page_reads_records_nested_under_data
    page = Drar::Page.parse(%({"data":{"records":[{"id":1},{"id":2}]}}))

    assert_equal 2, page.records.size
    assert_equal 2, page.total_count
    assert_equal 1, page.total_pages
    assert_equal 1, page.records.first["id"].as_i
  end

  def test_page_falls_back_to_the_total_field
    page = Drar::Page.parse(%({"data":[],"total":7}), per_page: 3)

    assert_empty page.records
    assert_equal 7, page.total_count
    assert_equal 3, page.total_pages
  end

  def test_page_of_an_empty_envelope_has_no_pages
    page = Drar::Page.parse(%({"results":[],"total_count":0}))

    assert_empty page.records
    assert_equal 0, page.total_count
    assert_equal 0, page.total_pages
  end

  def test_page_of_an_unknown_envelope_is_empty
    page = Drar::Page.parse("{}")

    assert_empty page.records
    assert_equal 0, page.total_count
    assert_equal 0, page.total_pages
  end

  def test_a_device_code_without_the_fields_the_flow_needs_is_refused
    error = assert_raises(Drar::Error) do
      Drar::DeviceCode.from_json(%({"user_code":"ABCD-EFGH"}))
    end

    assert_match "incomplete device code", error.message.to_s
  end

  def test_a_device_code_without_a_complete_link_has_one_built
    device = Drar::DeviceCode.from_json(
      %({"device_code":"d","user_code":"ABCD-EFGH","verification_uri":"https://example.test/device"}),
    )

    assert_nil device.verification_uri_complete
    assert_equal "https://example.test/device?user_code=ABCD-EFGH", device.complete_link
    assert_equal 900, device.expires_in
    assert_equal 5, device.interval
  end

  def test_device_code_normalizes_a_schemeless_verification_uri
    device = Drar::DeviceCode.from_json(
      %({"device_code":"d","user_code":"ABCD-EFGH","verification_uri":"web.localhost/device?client_id=abc"}),
    )

    assert_equal "https://web.localhost/device?client_id=abc", device.verification_uri
  end

  def test_device_code_builds_a_complete_link_with_https_for_a_schemeless_uri
    device = Drar::DeviceCode.from_json(
      %({"device_code":"d","user_code":"ABCD-EFGH","verification_uri":"web.localhost/device?client_id=abc"}),
    )

    assert_nil device.verification_uri_complete
    assert device.complete_link.starts_with?("https://")
    assert_equal "https://web.localhost/device?client_id=abc&user_code=ABCD-EFGH", device.complete_link
  end

  def test_device_code_uses_a_normalized_https_complete_uri
    device = Drar::DeviceCode.from_json(
      %({"device_code":"d","user_code":"ABCD-EFGH","verification_uri":"https://example.test/device","verification_uri_complete":"web.localhost/complete?client_id=abc"}),
    )

    assert_equal "https://web.localhost/complete?client_id=abc", device.verification_uri_complete
    assert_equal "https://web.localhost/complete?client_id=abc", device.complete_link
  end

  def test_device_code_leaves_an_already_schemed_uri_unchanged
    http_device = Drar::DeviceCode.from_json(
      %({"device_code":"d","user_code":"ABCD-EFGH","verification_uri":"http://app.example.com/device"}),
    )
    https_device = Drar::DeviceCode.from_json(
      %({"device_code":"d","user_code":"ABCD-EFGH","verification_uri":"https://app.example.com/device"}),
    )

    assert_equal "http://app.example.com/device", http_device.verification_uri
    assert_equal "https://app.example.com/device", https_device.verification_uri
  end

  def test_tokens_read_a_string_expiry
    tokens = Drar::Tokens.from_json(JSON.parse(%({"access_token":"a","expires_in":"60"})))

    assert_equal "a", tokens.access_token
    assert_equal 60, tokens.expires_in
  end

  def test_tokens_without_an_access_token_are_refused
    error = assert_raises(Drar::Error) do
      Drar::Tokens.from_json(JSON.parse(%({"refresh_token":"r"})))
    end

    assert_match "no access token", error.message.to_s
  end

  private def assert_update_field_error(
    fields : Hash(String, _),
    field : String,
    code : String,
    message : String,
  ) : Nil
    Drar::Fake::Server.run do |server|
      error = assert_raises(Drar::ClientError) do
        server.client.update_fulfillment_request(10, fields)
      end

      assert_instance_of Drar::ClientError, error
      assert_equal 422, error.response.try(&.status_code)
      body = JSON.parse(error.response.not_nil!.body)
      entry = body["error"]["fields"][field].as_a.first
      assert_equal code, entry["code"].as_s, "#{field} code"
      assert_equal message, entry["message"].as_s, "#{field} message"
    end
  end

  private def assert_create_field_error(
    fields : Hash(String, _),
    field : String,
    code : String,
    message : String,
  ) : Nil
    Drar::Fake::Server.run do |server|
      error = assert_raises(Drar::ClientError) do
        server.client.create_fulfillment_request(fields)
      end

      assert_instance_of Drar::ClientError, error
      assert_equal 422, error.response.try(&.status_code)
      body = JSON.parse(error.response.not_nil!.body)
      entry = body["error"]["fields"][field].as_a.first
      assert_equal code, entry["code"].as_s, "#{field} code"
      assert_equal message, entry["message"].as_s, "#{field} message"
    end
  end

  def test_update_fulfillment_request_puts_the_given_fields_with_json_types
    Drar::Fake::Server.run do |server|
      updated = server.client.update_fulfillment_request(10, {
        "reserved"              => 6,
        "printed"               => 3,
        "archived"              => false,
        "time_to_print"         => 90,
        "printer_model_id"      => 10,
        "touch"                 => false,
        "quality_check_comment" => "Looks good",
      })

      call = server.calls.last
      assert_equal "PUT", call.method
      assert_equal "/api/fulfillment_requests/10", call.path
      assert_equal "Bearer #{server.access_token}", call.headers["Authorization"]?
      body = JSON.parse(call.body.not_nil!)
      assert_equal %w[archived printed printer_model_id quality_check_comment reserved time_to_print touch], body.as_h.keys.sort!
      assert_equal 6, body["reserved"].as_i
      assert_equal 3, body["printed"].as_i
      assert_equal false, body["archived"].as_bool
      assert_equal 90, body["time_to_print"].as_i
      assert_equal 10, body["printer_model_id"].as_i
      assert_equal false, body["touch"].as_bool
      assert_equal "Looks good", body["quality_check_comment"].as_s

      assert_equal 10, updated["id"].as_i
      assert_equal 6, updated["reserved"].as_i
      assert_equal 3, updated["printed"].as_i
      assert_equal false, updated["archived"].as_bool
      assert_equal 90, updated["time_to_print"].as_i
      assert_equal 10, updated["printer_model_id"].as_i
      assert_equal "Looks good", updated["quality_check_comment"].as_s
    end
  end

  def test_update_fulfillment_request_sends_only_the_supplied_fields
    Drar::Fake::Server.run do |server|
      updated = server.client.update_fulfillment_request(10, {"reserved" => 6, "archived" => false})

      call = server.calls.last
      assert_equal "PUT", call.method
      assert_equal "/api/fulfillment_requests/10", call.path
      body = JSON.parse(call.body.not_nil!)
      assert_equal %w[archived reserved], body.as_h.keys.sort!
      assert_equal 6, body["reserved"].as_i
      assert_equal false, body["archived"].as_bool

      assert_equal 6, updated["reserved"].as_i
      assert_equal 2, updated["printed"].as_i
      assert_equal "approved", updated["state"].as_s
      stored = server.fulfillment_request_records.first
      assert_equal 6, stored["reserved"].as_i
      assert_equal false, stored["archived"].as_bool
      assert_equal 2, stored["printed"].as_i
    end
  end

  def test_update_fulfillment_request_accepts_keyword_fields
    Drar::Fake::Server.run do |server|
      updated = server.client.update_fulfillment_request(10, reserved: 6, archived: false)

      call = server.calls.last
      assert_equal "PUT", call.method
      assert_equal "/api/fulfillment_requests/10", call.path
      assert_equal "Bearer #{server.access_token}", call.headers["Authorization"]?
      body = JSON.parse(call.body.not_nil!)
      assert_equal %w[archived reserved], body.as_h.keys.sort!
      assert_equal 6, body["reserved"].as_i
      assert_equal false, body["archived"].as_bool
      assert_equal 6, updated["reserved"].as_i
      assert_equal false, updated["archived"].as_bool
    end
  end

  def test_update_fulfillment_request_touch_updates_updated_at
    Drar::Fake::Server.run do |server|
      before = server.fulfillment_request_records.first["updated_at"].as_s

      updated = server.client.update_fulfillment_request(10, touch: true)

      refute_equal before, updated["updated_at"].as_s
      refute_equal "2026-11-30T10:00:00Z", updated["updated_at"].as_s
      assert_equal updated["updated_at"].as_s, server.fulfillment_request_records.first["updated_at"].as_s
    end
  end

  def test_update_fulfillment_request_of_an_unknown_id_raises_client_error
    Drar::Fake::Server.run do |server|
      error = assert_raises(Drar::ClientError) do
        server.client.update_fulfillment_request(999, reserved: 6)
      end

      assert_instance_of Drar::ClientError, error
      assert_equal 404, error.response.try(&.status_code)
      assert_match "unknown record", error.message.to_s
      assert_equal "/api/fulfillment_requests/999", server.calls.last.path
    end
  end

  def test_update_fulfillment_request_rejects_negative_quantities
    assert_update_field_error(
      {"reserved" => -1},
      "reserved_quantity",
      "greater_than_or_equal_to",
      "must be greater than or equal to 0",
    )
    assert_update_field_error(
      {"printed" => -1},
      "fullfilled_quantity",
      "greater_than_or_equal_to",
      "must be greater than or equal to 0",
    )
  end

  def test_update_fulfillment_request_rejects_non_integer_numeric_fields
    {
      "reserved"         => ["abc", 1.5],
      "printed"          => ["abc", 1.5],
      "time_to_print"    => ["abc", 1.5],
      "printer_model_id" => ["abc", 1.5],
    }.each do |field, values|
      values.each do |value|
        assert_update_field_error({field => value}, field, "invalid", "is not a number")
      end
    end
  end

  def test_update_fulfillment_request_rejects_non_boolean_flags
    assert_update_field_error({"archived" => "maybe"}, "archived", "invalid", "is not valid")
    assert_update_field_error({"archived" => 1}, "archived", "invalid", "is not valid")
    assert_update_field_error({"touch" => "maybe"}, "touch", "invalid", "is not valid")
    assert_update_field_error({"touch" => 1}, "touch", "invalid", "is not valid")
  end

  def test_update_fulfillment_request_rejects_a_too_long_quality_check_comment
    assert_update_field_error(
      {"quality_check_comment" => "a" * 2001},
      "quality_check_comment",
      "too_long",
      "is too long (maximum is 2000 characters)",
    )
  end

  def test_update_fulfillment_request_accepts_a_2000_character_quality_check_comment
    Drar::Fake::Server.run do |server|
      comment = "a" * 2000

      updated = server.client.update_fulfillment_request(10, quality_check_comment: comment)

      assert_equal comment, updated["quality_check_comment"].as_s
    end
  end

  def test_create_fulfillment_request_posts_the_given_fields_with_json_types
    Drar::Fake::Server.run do |server|
      created = server.client.create_fulfillment_request({
        "request_id"        => 1,
        "reserved_quantity" => 5,
        "time_to_print"     => 90,
        "printer_id"        => 7,
      })

      call = server.calls.last
      assert_equal "POST", call.method
      assert_equal "/api/fulfillment_requests", call.path
      assert_equal "Bearer #{server.access_token}", call.headers["Authorization"]?
      body = JSON.parse(call.body.not_nil!)
      assert_equal %w[printer_id request_id reserved_quantity time_to_print], body.as_h.keys.sort!
      assert_equal 1, body["request_id"].as_i
      assert_equal 5, body["reserved_quantity"].as_i
      assert_equal 90, body["time_to_print"].as_i
      assert_equal 7, body["printer_id"].as_i

      assert_equal 11, created["id"].as_i
      assert_equal 5, created["reserved"].as_i
    end
  end

  def test_create_fulfillment_request_creates_a_fulfillment_request_record
    Drar::Fake::Server.run do |server|
      created = server.client.create_fulfillment_request({"request_id" => 1, "reserved_quantity" => 5})

      stored = server.fulfillment_request_records.last
      assert_equal 2, server.fulfillment_request_records.size
      [created, stored].each do |record|
        assert_equal 11, record["id"].as_i
        assert_equal "application", record["state"].as_s
        assert_equal 1, record["request"]["id"].as_i
        assert_equal "Tourniquet", record["request"]["product"]["name_uk"].as_s
        assert_equal 5, record["reserved"].as_i
        assert_equal 0, record["printed"].as_i
        assert_equal 0, record["shipped"].as_i
        assert_equal false, record["archived"].as_bool
        assert_equal 1, record["request_id"].as_i
        assert_equal 5, record["reserved_quantity"].as_i
        assert_equal 0, record["fullfilled_quantity"].as_i
        Time.parse_rfc3339(record["created_at"].as_s)
        Time.parse_rfc3339(record["updated_at"].as_s)
      end
    end
  end

  def test_fake_server_answers_201_created_for_a_new_fulfillment_request
    Drar::Fake::Server.run do |server|
      response = server.client.auth_request(
        "POST",
        "/api/fulfillment_requests",
        json: %({"request_id":1,"reserved_quantity":5}),
      )

      assert_equal 201, response.status_code
      created = JSON.parse(response.body)
      assert_equal 11, created["id"].as_i
      assert_equal "application", created["state"].as_s
    end
  end

  def test_create_fulfillment_request_accepts_keyword_fields
    Drar::Fake::Server.run do |server|
      created = server.client.create_fulfillment_request(
        request_id: 1,
        reserved_quantity: 7,
        time_to_print: 45,
        printer_id: 7,
      )

      call = server.calls.last
      assert_equal "POST", call.method
      assert_equal "/api/fulfillment_requests", call.path
      body = JSON.parse(call.body.not_nil!)
      assert_equal %w[printer_id request_id reserved_quantity time_to_print], body.as_h.keys.sort!
      assert_equal 1, body["request_id"].as_i
      assert_equal 7, body["reserved_quantity"].as_i
      assert_equal 45, body["time_to_print"].as_i
      assert_equal 7, body["printer_id"].as_i

      assert_equal 7, created["reserved"].as_i
      assert_equal 45, created["time_to_print"].as_i
      assert_equal 7, created["printer_id"].as_i
      stored = server.fulfillment_request_records.last
      assert_equal 45, stored["time_to_print"].as_i
      assert_equal 7, stored["printer_id"].as_i
    end
  end

  def test_create_fulfillment_request_accepts_the_reserved_quantity_bounds
    [1, 100000].each do |quantity|
      Drar::Fake::Server.run do |server|
        created = server.client.create_fulfillment_request({"request_id" => 1, "reserved_quantity" => quantity})

        assert_equal 11, created["id"].as_i
        assert_equal quantity, created["reserved"].as_i
        assert_equal quantity, server.fulfillment_request_records.last["reserved_quantity"].as_i
      end
    end
  end

  def test_create_fulfillment_request_rejects_missing_fields
    assert_create_field_error(
      {"reserved_quantity" => 5},
      "request_id",
      "presence",
      "is missing",
    )

    Drar::Fake::Server.run do |server|
      error = assert_raises(Drar::ClientError) do
        server.client.create_fulfillment_request({"request_id" => 1})
      end

      assert_equal 422, error.response.try(&.status_code)
      body = JSON.parse(error.response.not_nil!.body)
      entries = body["error"]["fields"]["reserved_quantity"].as_a.map do |entry|
        {entry["code"].as_s, entry["message"].as_s}
      end
      assert_equal 2, entries.size
      assert_includes entries, {"presence", "is missing"}
      assert_includes entries, {"values", "does not have a valid value"}
    end
  end

  def test_create_fulfillment_request_rejects_reserved_quantity_out_of_range
    [-1, 0, 100001].each do |quantity|
      assert_create_field_error(
        {"request_id" => 1, "reserved_quantity" => quantity},
        "reserved_quantity",
        "values",
        "does not have a valid value",
      )
    end
  end

  def test_create_fulfillment_request_rejects_non_integer_numeric_fields
    {
      "request_id"        => ["abc", 1.5],
      "reserved_quantity" => ["abc", 1.5],
      "time_to_print"     => ["abc", 1.5],
      "printer_id"        => ["abc", 1.5],
    }.each do |field, values|
      values.each do |value|
        fields = {} of String => String | Int32 | Float64
        fields["request_id"] = 1
        fields["reserved_quantity"] = 5
        fields[field] = value
        assert_create_field_error(fields, field, "invalid", "is not a number")
      end
    end
  end

  def test_create_fulfillment_request_of_an_unknown_request_raises_client_error
    Drar::Fake::Server.run do |server|
      error = assert_raises(Drar::ClientError) do
        server.client.create_fulfillment_request({"request_id" => 999, "reserved_quantity" => 5})
      end

      assert_instance_of Drar::ClientError, error
      assert_equal 404, error.response.try(&.status_code)
      assert_match "unknown record", error.message.to_s
      assert_equal "/api/fulfillment_requests", server.calls.last.path
      assert_equal 1, server.fulfillment_request_records.size
    end
  end

  private def assert_create_fulfillment_report_field_error(
    fields : Hash(String, _),
    field : String,
  ) : Nil
    Drar::Fake::Server.run do |server|
      error = assert_raises(Drar::ClientError) do
        server.client.create_fulfillment_report(fields)
      end

      assert_instance_of Drar::ClientError, error
      assert_equal 422, error.response.try(&.status_code)
      body = JSON.parse(error.response.not_nil!.body)
      entries = body["error"]["fields"][field]?.try(&.as_a?)
      refute_nil entries, "expected a field error for #{field}"
      refute_empty entries.not_nil!
    end
  end

  def test_create_fulfillment_report_posts_the_required_fields_with_json_types
    Drar::Fake::Server.run do |server|
      created = server.client.create_fulfillment_report({
        "fulfillment_request_id" => 10,
        "quantity_sent"          => 5,
      })

      call = server.calls.last
      assert_equal "POST", call.method
      assert_equal "/api/fulfillment_reports", call.path
      assert_equal "Bearer fake-access-token", call.headers["Authorization"]?

      body = JSON.parse(call.body.not_nil!)
      assert_equal %w[fulfillment_request_id quantity_sent], body.as_h.keys.sort!
      assert_equal 10, body["fulfillment_request_id"].as_i
      assert_equal 5, body["quantity_sent"].as_i

      assert_equal 21, created["id"].as_i
      assert_equal 5, created["quantity_sent"].as_i
      assert_equal "np", created["shipping_method"].as_s
      assert_equal 2, server.fulfillment_report_records.size
      assert_equal 21, server.fulfillment_report_records.last["id"].as_i
    end
  end

  def test_create_fulfillment_report_sends_the_optional_fields
    Drar::Fake::Server.run do |server|
      comment = "Sent in two boxes"

      created = server.client.create_fulfillment_report({
        "fulfillment_request_id"      => 10,
        "quantity_sent"               => 100000,
        "fulfillment_request_comment" => comment,
      })

      body = JSON.parse(server.calls.last.body.not_nil!)
      assert_equal %w[
        fulfillment_request_comment
        fulfillment_request_id
        quantity_sent
      ], body.as_h.keys.sort!
      assert_equal 10, body["fulfillment_request_id"].as_i
      assert_equal 100000, body["quantity_sent"].as_i
      assert_equal comment, body["fulfillment_request_comment"].as_s

      assert_equal 21, created["id"].as_i
      assert_equal 100000, created["quantity_sent"].as_i
      assert_equal comment, created["fulfillment_request_comment"].as_s
    end
  end

  def test_create_fulfillment_report_accepts_keyword_fields
    Drar::Fake::Server.run do |server|
      created = server.client.create_fulfillment_report(
        fulfillment_request_id: 10,
        quantity_sent: 3,
        fulfillment_request_comment: "At the door",
      )

      call = server.calls.last
      assert_equal "POST", call.method
      assert_equal "/api/fulfillment_reports", call.path
      assert_equal "Bearer fake-access-token", call.headers["Authorization"]?

      body = JSON.parse(call.body.not_nil!)
      assert_equal %w[
        fulfillment_request_comment
        fulfillment_request_id
        quantity_sent
      ], body.as_h.keys.sort!
      assert_equal 10, body["fulfillment_request_id"].as_i
      assert_equal 3, body["quantity_sent"].as_i
      assert_equal "At the door", body["fulfillment_request_comment"].as_s

      assert_equal 21, created["id"].as_i
      assert_equal 3, created["quantity_sent"].as_i
      assert_equal "At the door", created["fulfillment_request_comment"].as_s
    end
  end

  def test_create_fulfillment_report_accepts_a_2000_character_comment
    Drar::Fake::Server.run do |server|
      comment = "a" * 2000

      created = server.client.create_fulfillment_report({
        "fulfillment_request_id"      => 10,
        "quantity_sent"               => 1,
        "fulfillment_request_comment" => comment,
      })

      assert_equal comment, created["fulfillment_request_comment"].as_s
    end
  end

  def test_create_fulfillment_report_rejects_missing_required_fields
    assert_create_fulfillment_report_field_error(
      {"fulfillment_request_id" => 10},
      "quantity_sent",
    )
    assert_create_fulfillment_report_field_error(
      {"quantity_sent" => 1},
      "fulfillment_request_id",
    )
    assert_create_fulfillment_report_field_error(
      {} of String => Int32,
      "fulfillment_request_id",
    )
  end

  def test_create_fulfillment_report_rejects_invalid_fulfillment_request_ids
    [0, -1, 1.5, "abc"].each do |value|
      assert_create_fulfillment_report_field_error(
        {"fulfillment_request_id" => value, "quantity_sent" => 1},
        "fulfillment_request_id",
      )
    end
  end

  def test_create_fulfillment_report_rejects_invalid_quantities
    [0, -1, 1.5, 100001, "abc"].each do |value|
      assert_create_fulfillment_report_field_error(
        {"fulfillment_request_id" => 10, "quantity_sent" => value},
        "quantity_sent",
      )
    end
  end

  def test_create_fulfillment_report_rejects_a_too_long_comment
    assert_create_fulfillment_report_field_error(
      {
        "fulfillment_request_id"      => 10,
        "quantity_sent"               => 1,
        "fulfillment_request_comment" => "a" * 2001,
      },
      "fulfillment_request_comment",
    )
  end

  def test_create_fulfillment_report_of_an_unknown_fulfillment_request_raises_client_error
    Drar::Fake::Server.run do |server|
      error = assert_raises(Drar::ClientError) do
        server.client.create_fulfillment_report({
          "fulfillment_request_id" => 999,
          "quantity_sent"          => 1,
        })
      end

      assert_instance_of Drar::ClientError, error
      assert_equal 404, error.response.try(&.status_code)
      assert_match "unknown record", error.message.to_s
      assert_equal "/api/fulfillment_reports", server.calls.last.path
    end
  end

  private def seed_cancelable_fulfillment_request(
    server : Drar::Fake::Server,
    state : String = "accepted",
  ) : Nil
    server.fulfillment_request_records.clear
    server.fulfillment_request_records << JSON.parse(
      %({"id": 10, "state": "#{state}", "request": {"id": 1, "product": {"name_uk": "Tourniquet"}}, "archived": true, "reserved": 4, "printed": 2, "shipped": 1, "time_to_print": 90, "created_at": "2026-11-30T10:00:00Z", "updated_at": "2026-11-30T10:00:00Z"}),
    )
  end

  private def assert_cancel_field_error(
    fields : Hash(String, _),
    field : String,
    code : String,
    message : String,
  ) : Nil
    Drar::Fake::Server.run do |server|
      seed_cancelable_fulfillment_request(server)
      error = assert_raises(Drar::ClientError) do
        server.client.cancel_fulfillment_request(10, fields)
      end

      assert_instance_of Drar::ClientError, error
      assert_equal 422, error.response.try(&.status_code)
      body = JSON.parse(error.response.not_nil!.body)
      entry = body["error"]["fields"][field].as_a.first
      assert_equal code, entry["code"].as_s, "#{field} code"
      assert_equal message, entry["message"].as_s, "#{field} message"
    end
  end

  def test_cancel_fulfillment_request_posts_an_empty_json_body
    Drar::Fake::Server.run do |server|
      seed_cancelable_fulfillment_request(server)

      cancelled = server.client.cancel_fulfillment_request("10")

      call = server.calls.last
      assert_equal "POST", call.method
      assert_equal "/api/fulfillment_requests/10/cancel", call.path
      assert_equal "Bearer #{server.access_token}", call.headers["Authorization"]?
      assert_equal "{}", call.body.not_nil!
      assert_equal 10, cancelled["id"].as_i
    end
  end

  def test_cancel_fulfillment_request_sends_hash_fields_with_json_types
    Drar::Fake::Server.run do |server|
      seed_cancelable_fulfillment_request(server)

      cancelled = server.client.cancel_fulfillment_request(10, {"archived" => true})

      call = server.calls.last
      assert_equal "POST", call.method
      assert_equal "/api/fulfillment_requests/10/cancel", call.path
      assert_equal %({"archived":true}), call.body.not_nil!
      assert_equal true, cancelled["archived"].as_bool
    end
  end

  def test_cancel_fulfillment_request_accepts_keyword_fields
    [{true, %({"archived":true})}, {false, %({"archived":false})}].each do |archived, expected_body|
      Drar::Fake::Server.run do |server|
        seed_cancelable_fulfillment_request(server)

        cancelled = server.client.cancel_fulfillment_request(10, archived: archived)

        assert_equal expected_body, server.calls.last.body.not_nil!
        assert_equal archived, cancelled["archived"].as_bool
        assert_equal archived, server.fulfillment_request_records.first["archived"].as_bool
      end
    end
  end

  def test_cancel_fulfillment_request_updates_the_stored_record
    Drar::Fake::Server.run do |server|
      seed_cancelable_fulfillment_request(server)
      before_updated_at = server.fulfillment_request_records.first["updated_at"].as_s

      cancelled = server.client.cancel_fulfillment_request(10)
      stored = server.fulfillment_request_records.first

      [cancelled, stored].each do |record|
        assert_equal 10, record["id"].as_i
        assert_equal "cancelled", record["state"].as_s
        assert_equal false, record["archived"].as_bool
        assert_equal 1, record["reserved"].as_i
        assert_equal 1, record["printed"].as_i
        assert_equal 1, record["shipped"].as_i
        assert_equal "2026-11-30T10:00:00Z", record["created_at"].as_s
        assert_equal 1, record["request"]["id"].as_i
        assert_equal "Tourniquet", record["request"]["product"]["name_uk"].as_s
        assert_equal 90, record["time_to_print"].as_i
        refute_equal before_updated_at, record["updated_at"].as_s
        Time.parse_rfc3339(record["updated_at"].as_s)
      end
      assert_equal cancelled["updated_at"].as_s, stored["updated_at"].as_s
    end
  end

  def test_cancel_fulfillment_request_works_for_each_allowed_state
    ["application", "accepted", "rejected"].each do |state|
      Drar::Fake::Server.run do |server|
        seed_cancelable_fulfillment_request(server, state)

        cancelled = server.client.cancel_fulfillment_request(10)

        assert_equal "cancelled", cancelled["state"].as_s, state
        assert_equal "cancelled", server.fulfillment_request_records.first["state"].as_s, state
        assert_equal 1, cancelled["reserved"].as_i, state
        assert_equal 1, cancelled["printed"].as_i, state
      end
    end
  end

  def test_cancel_fulfillment_request_rejects_non_boolean_archived
    assert_cancel_field_error({"archived" => "maybe"}, "archived", "invalid", "is not valid")
  end

  def test_cancel_fulfillment_request_of_a_non_cancelable_record_raises_client_error
    ["cancelled", "fulfilled"].each do |state|
      Drar::Fake::Server.run do |server|
        seed_cancelable_fulfillment_request(server, state)
        before = server.fulfillment_request_records.first.to_json

        error = assert_raises(Drar::ClientError) do
          server.client.cancel_fulfillment_request(10)
        end

        assert_instance_of Drar::ClientError, error
        assert_equal 404, error.response.try(&.status_code)
        assert_match "unknown record", error.message.to_s
        assert_equal "POST", server.calls.last.method
        assert_equal "/api/fulfillment_requests/10/cancel", server.calls.last.path
        assert_equal before, server.fulfillment_request_records.first.to_json
      end
    end
  end

  alias MultipartPart = NamedTuple(headers: Hash(String, String), body: String)

  private def with_temp_file(name : String, content : String = "image-bytes", &)
    directory = File.join(Dir.tempdir, "drarctl-client-attach-test-#{Process.pid}-#{Random::Secure.hex(8)}")
    Dir.mkdir_p(directory)
    path = File.join(directory, name)
    File.write(path, content)

    begin
      yield path
    ensure
      FileUtils.rm_rf(directory)
    end
  end

  private def with_sparse_file(name : String, size : UInt64, &)
    directory = File.join(Dir.tempdir, "drarctl-client-attach-test-#{Process.pid}-#{Random::Secure.hex(8)}")
    Dir.mkdir_p(directory)
    path = File.join(directory, name)
    File.open(path, "w", &.truncate(size))

    begin
      yield path
    ensure
      FileUtils.rm_rf(directory)
    end
  end

  private def multipart_parts(body : String, content_type : String) : Array(MultipartPart)
    match = content_type.match(/boundary=([^;]+)/)
    raise "no multipart boundary in #{content_type.inspect}" unless match

    boundary = match[1].strip('"')
    delimiter = "--#{boundary}"
    parts = [] of MultipartPart

    body.split(delimiter).each do |chunk|
      next if chunk.empty?
      next if chunk.starts_with?("--")

      chunk = chunk.sub(/\A\r\n/, "")
      split_at = chunk.index("\r\n\r\n")
      next unless split_at

      headers_text = chunk[0, split_at]
      content = chunk[(split_at + 4)..].chomp("\r\n")
      headers = {} of String => String
      headers_text.split("\r\n").each do |line|
        name, colon, value = line.partition(':')
        next unless colon == ":"
        headers[name.strip.downcase] = value.strip
      end
      parts << {headers: headers, body: content}
    end

    parts
  end

  private def multipart_field(parts : Array(MultipartPart), field_name : String) : MultipartPart
    part = parts.find do |candidate|
      disposition = candidate[:headers]["content-disposition"]?
      disposition && disposition.includes?(%(name="#{field_name}"))
    end
    assert part, "missing multipart field #{field_name}"
    part.not_nil!
  end

  private def multipart_file_part(parts : Array(MultipartPart)) : MultipartPart
    part = parts.find do |candidate|
      disposition = candidate[:headers]["content-disposition"]?
      disposition && disposition.includes?(%(name="file"))
    end
    assert part, "missing multipart file part"
    part.not_nil!
  end

  private def multipart_bytes(
    fields : Hash(String, String),
    file : NamedTuple(filename: String, content_type: String, body: String)? = nil,
    boundary : String = "drar-test-boundary",
  ) : String
    String.build do |io|
      fields.each do |name, value|
        io << "--" << boundary << "\r\n"
        io << %(Content-Disposition: form-data; name="#{name}") << "\r\n\r\n"
        io << value << "\r\n"
      end
      if file
        io << "--" << boundary << "\r\n"
        io << %(Content-Disposition: form-data; name="file"; filename="#{file[:filename]}") << "\r\n"
        io << "Content-Type: " << file[:content_type] << "\r\n\r\n"
        io << file[:body] << "\r\n"
      end
      io << "--" << boundary << "--\r\n"
    end
  end

  private def post_multipart(server : Drar::Fake::Server, body : String, boundary : String = "drar-test-boundary") : HTTP::Client::Response
    headers = HTTP::Headers.new
    headers["Accept"] = "application/json"
    headers["Authorization"] = "Bearer #{server.access_token}"
    headers["Content-Type"] = "multipart/form-data; boundary=#{boundary}"

    HTTP::Client.post("#{server.api_url}/api/attachments", headers: headers, body: body)
  end

  private def assert_attachment_field_error(
    response : HTTP::Client::Response,
    field : String,
    code : String,
    message : String? = nil,
  ) : Nil
    assert_equal 422, response.status_code
    body = JSON.parse(response.body)
    entries = body["error"]["fields"][field]?.try(&.as_a?)
    refute_nil entries, "missing field error for #{field}"
    entry = entries.not_nil!.first
    assert_equal code, entry["code"].as_s
    assert_equal message, entry["message"].as_s if message
  end

  private def has_quality_check?(record : JSON::Any, attachment_id : Int32) : Bool
    checks = record["quality_checks"]?.try(&.as_a?) || [] of JSON::Any
    checks.any? { |entry| entry["id"]?.try(&.as_i?) == attachment_id }
  end

  def test_attach_fulfillment_request_image_posts_multipart_fields_and_file
    Drar::Fake::Server.run do |server|
      with_temp_file("photo.jpg", "image-bytes") do |path|
        attachment = server.client.attach_fulfillment_request_image(10, path)

        assert_equal 1, attachment["id"].as_i
        assert_equal "photo.jpg", attachment["filename"].as_s
        assert_equal "image/jpeg", attachment["content_type"].as_s
        assert_equal 11, attachment["byte_size"].as_i
        ["url", "thumb_url", "medium_url", "landing_url", "big_landing_url"].each do |key|
          refute_empty attachment[key].as_s, key
        end
        Time.parse_rfc3339(attachment["created_at"].as_s)

        assert_equal 1, server.calls.size
        call = server.calls.last
        assert_equal "POST", call.method
        assert_equal "/api/attachments", call.path
        assert_equal "Bearer #{server.access_token}", call.headers["Authorization"]?
        assert_equal "application/json", call.headers["Accept"]?
        content_type = call.headers["Content-Type"]?
        refute_nil content_type
        assert content_type.not_nil!.starts_with?("multipart/form-data; boundary=")

        parts = multipart_parts(call.body.not_nil!, content_type.not_nil!)
        assert_equal "FulfillmentRequest", multipart_field(parts, "record_type")[:body]
        assert_equal "10", multipart_field(parts, "record_id")[:body]
        assert_equal "quality_checks", multipart_field(parts, "name")[:body]

        file = multipart_file_part(parts)
        assert_includes file[:headers]["content-disposition"].not_nil!, %(filename="photo.jpg")
        assert_equal "image/jpeg", file[:headers]["content-type"]
        assert_equal "image-bytes", file[:body]
      end
    end
  end

  def test_cancel_fulfillment_request_of_an_unknown_id_raises_client_error
    Drar::Fake::Server.run do |server|
      error = assert_raises(Drar::ClientError) do
        server.client.cancel_fulfillment_request(999)
      end

      assert_instance_of Drar::ClientError, error
      assert_equal 404, error.response.try(&.status_code)
      assert_match "unknown record", error.message.to_s
      assert_equal "POST", server.calls.last.method
      assert_equal "/api/fulfillment_requests/999/cancel", server.calls.last.path
    end
  end

  def test_fake_server_answers_201_created_for_a_cancelled_fulfillment_request
    Drar::Fake::Server.run do |server|
      seed_cancelable_fulfillment_request(server)

      response = server.client.auth_request(
        "POST",
        "/api/fulfillment_requests/10/cancel",
        json: "{}",
      )

      assert_equal 201, response.status_code
      cancelled = JSON.parse(response.body)
      assert_equal 10, cancelled["id"].as_i
      assert_equal "cancelled", cancelled["state"].as_s
    end
  end

  private def with_fulfillment_request_state(
    server : Drar::Fake::Server,
    state : String,
    archived : Bool,
    reserved : Int32 = 4,
    printed : Int32 = 2,
    shipped : Int32 = 1,
  ) : Nil
    server.fulfillment_request_records.clear
    server.fulfillment_request_records << JSON.parse(
      %({"id": 10, "state": "#{state}", "request": {"id": 1}, "archived": #{archived}, "reserved": #{reserved}, "printed": #{printed}, "shipped": #{shipped}, "created_at": "2026-11-30T10:00:00Z", "updated_at": "2026-11-30T10:00:00Z"}),
    )
  end

  def test_archive_fulfillment_request_puts_archived_true_and_returns_the_record
    Drar::Fake::Server.run do |server|
      with_fulfillment_request_state(server, "accepted", false)

      updated = server.client.archive_fulfillment_request(10)

      assert_equal 1, server.calls.size
      call = server.calls.last
      assert_equal "PUT", call.method
      assert_equal "/api/fulfillment_requests/10", call.path
      assert_equal "Bearer fake-access-token", call.headers["Authorization"]?
      assert_equal %({"archived":true}), call.body
      assert_equal 10, updated["id"].as_i
      assert_equal true, updated["archived"].as_bool
      assert_equal "cancelled", updated["state"].as_s
      assert_equal 1, updated["reserved"].as_i
      assert_equal 1, updated["printed"].as_i
      assert_equal 1, updated["shipped"].as_i
      stored = server.fulfillment_request_records.first
      assert_equal true, stored["archived"].as_bool
      assert_equal "cancelled", stored["state"].as_s
      assert_equal 1, stored["reserved"].as_i
      assert_equal 1, stored["printed"].as_i
      assert_equal 1, stored["shipped"].as_i
    end
  end

  def test_archive_fulfillment_request_accepts_a_string_id
    Drar::Fake::Server.run do |server|
      with_fulfillment_request_state(server, "application", false)

      updated = server.client.archive_fulfillment_request("10")

      assert_equal 1, server.calls.size
      call = server.calls.last
      assert_equal "PUT", call.method
      assert_equal "/api/fulfillment_requests/10", call.path
      assert_equal %({"archived":true}), call.body
      assert_equal 10, updated["id"].as_i
      assert_equal true, updated["archived"].as_bool
      assert_equal "cancelled", updated["state"].as_s
      assert_equal 1, updated["reserved"].as_i
      assert_equal 1, updated["printed"].as_i
      assert_equal 1, updated["shipped"].as_i
      stored = server.fulfillment_request_records.first
      assert_equal true, stored["archived"].as_bool
      assert_equal "cancelled", stored["state"].as_s
      assert_equal 1, stored["reserved"].as_i
      assert_equal 1, stored["printed"].as_i
      assert_equal 1, stored["shipped"].as_i
    end
  end

  def test_archive_fulfillment_request_of_an_unknown_id_raises_client_error
    Drar::Fake::Server.run do |server|
      error = assert_raises(Drar::ClientError) do
        server.client.archive_fulfillment_request(999)
      end

      assert_instance_of Drar::ClientError, error
      assert_equal 404, error.response.try(&.status_code)
      assert_match "unknown record", error.message.to_s
      assert_equal 1, server.calls.size
      call = server.calls.last
      assert_equal "PUT", call.method
      assert_equal "/api/fulfillment_requests/999", call.path
      assert_equal %({"archived":true}), call.body
    end
  end

  def test_fake_server_archiving_an_active_fulfillment_request_cancels_it
    ["application", "accepted"].each do |state|
      Drar::Fake::Server.run do |server|
        with_fulfillment_request_state(server, state, false)

        updated = server.client.update_fulfillment_request(10, archived: true)

        assert_equal true, updated["archived"].as_bool, state
        assert_equal "cancelled", updated["state"].as_s, state
        assert_equal 1, updated["reserved"].as_i, state
        assert_equal 1, updated["printed"].as_i, state
        assert_equal 1, updated["shipped"].as_i, state
        stored = server.fulfillment_request_records.first
        assert_equal true, stored["archived"].as_bool, state
        assert_equal "cancelled", stored["state"].as_s, state
        assert_equal 1, stored["reserved"].as_i, state
        assert_equal 1, stored["printed"].as_i, state
        assert_equal 1, stored["shipped"].as_i, state
      end
    end
  end

  def test_fake_server_archiving_a_fully_shipped_accepted_request_fulfills_it
    Drar::Fake::Server.run do |server|
      with_fulfillment_request_state(server, "accepted", false, reserved: 1, printed: 0, shipped: 200)

      updated = server.client.update_fulfillment_request(10, archived: true)

      assert_equal true, updated["archived"].as_bool
      assert_equal "fulfilled", updated["state"].as_s
      assert_equal 200, updated["reserved"].as_i
      assert_equal 200, updated["printed"].as_i
      assert_equal 200, updated["shipped"].as_i
      stored = server.fulfillment_request_records.first
      assert_equal true, stored["archived"].as_bool
      assert_equal "fulfilled", stored["state"].as_s
      assert_equal 200, stored["reserved"].as_i
      assert_equal 200, stored["printed"].as_i
      assert_equal 200, stored["shipped"].as_i
    end
  end

  def test_fake_server_archiving_a_fully_shipped_application_request_at_the_reserved_boundary_fulfills_it
    Drar::Fake::Server.run do |server|
      with_fulfillment_request_state(server, "application", false, reserved: 4, printed: 2, shipped: 4)

      updated = server.client.update_fulfillment_request(10, archived: true)

      assert_equal true, updated["archived"].as_bool
      assert_equal "fulfilled", updated["state"].as_s
      assert_equal 4, updated["reserved"].as_i
      assert_equal 4, updated["printed"].as_i
      assert_equal 4, updated["shipped"].as_i
      stored = server.fulfillment_request_records.first
      assert_equal true, stored["archived"].as_bool
      assert_equal "fulfilled", stored["state"].as_s
      assert_equal 4, stored["reserved"].as_i
      assert_equal 4, stored["printed"].as_i
      assert_equal 4, stored["shipped"].as_i
    end
  end

  def test_fake_server_archiving_an_active_request_with_zero_reserved_cancels_it
    Drar::Fake::Server.run do |server|
      with_fulfillment_request_state(server, "accepted", false, reserved: 0, printed: 0, shipped: 3)

      updated = server.client.update_fulfillment_request(10, archived: true)

      assert_equal true, updated["archived"].as_bool
      assert_equal "cancelled", updated["state"].as_s
      assert_equal 3, updated["reserved"].as_i
      assert_equal 3, updated["printed"].as_i
      assert_equal 3, updated["shipped"].as_i
      stored = server.fulfillment_request_records.first
      assert_equal true, stored["archived"].as_bool
      assert_equal "cancelled", stored["state"].as_s
      assert_equal 3, stored["reserved"].as_i
      assert_equal 3, stored["printed"].as_i
      assert_equal 3, stored["shipped"].as_i
    end
  end

  def test_fake_server_archiving_a_terminal_fulfillment_request_keeps_its_state_and_counters
    ["fulfilled", "cancelled", "rejected"].each do |state|
      Drar::Fake::Server.run do |server|
        with_fulfillment_request_state(server, state, false)

        updated = server.client.update_fulfillment_request(10, archived: true)

        assert_equal true, updated["archived"].as_bool, state
        assert_equal state, updated["state"].as_s, state
        assert_equal 4, updated["reserved"].as_i, state
        assert_equal 2, updated["printed"].as_i, state
        assert_equal 1, updated["shipped"].as_i, state
        stored = server.fulfillment_request_records.first
        assert_equal true, stored["archived"].as_bool, state
        assert_equal state, stored["state"].as_s, state
        assert_equal 4, stored["reserved"].as_i, state
        assert_equal 2, stored["printed"].as_i, state
        assert_equal 1, stored["shipped"].as_i, state
      end
    end
  end

  def test_fake_server_archiving_a_non_real_state_keeps_its_state_and_counters
    Drar::Fake::Server.run do |server|
      with_fulfillment_request_state(server, "approved", false)

      updated = server.client.update_fulfillment_request(10, archived: true)

      assert_equal true, updated["archived"].as_bool
      assert_equal "approved", updated["state"].as_s
      assert_equal 4, updated["reserved"].as_i
      assert_equal 2, updated["printed"].as_i
      assert_equal 1, updated["shipped"].as_i
      stored = server.fulfillment_request_records.first
      assert_equal true, stored["archived"].as_bool
      assert_equal "approved", stored["state"].as_s
      assert_equal 4, stored["reserved"].as_i
      assert_equal 2, stored["printed"].as_i
      assert_equal 1, stored["shipped"].as_i
    end
  end

  def test_fake_server_unarchiving_a_fulfillment_request_keeps_its_state_and_counters
    Drar::Fake::Server.run do |server|
      with_fulfillment_request_state(server, "accepted", true)

      updated = server.client.update_fulfillment_request(10, archived: false)

      call = server.calls.last
      assert_equal "PUT", call.method
      assert_equal "/api/fulfillment_requests/10", call.path
      assert_equal %({"archived":false}), call.body
      assert_equal false, updated["archived"].as_bool
      assert_equal "accepted", updated["state"].as_s
      assert_equal 4, updated["reserved"].as_i
      assert_equal 2, updated["printed"].as_i
      assert_equal 1, updated["shipped"].as_i
      stored = server.fulfillment_request_records.first
      assert_equal false, stored["archived"].as_bool
      assert_equal "accepted", stored["state"].as_s
      assert_equal 4, stored["reserved"].as_i
      assert_equal 2, stored["printed"].as_i
      assert_equal 1, stored["shipped"].as_i
    end
  end

  def test_attach_fulfillment_request_image_accepts_a_string_id
    Drar::Fake::Server.run do |server|
      with_temp_file("photo.png", "png-bytes") do |path|
        server.client.attach_fulfillment_request_image("10", path)

        call = server.calls.last
        parts = multipart_parts(call.body.not_nil!, call.headers["Content-Type"].not_nil!)
        assert_equal "10", multipart_field(parts, "record_id")[:body]
      end
    end
  end

  def test_attach_fulfillment_request_image_maps_file_extensions_to_content_types
    {
      "photo.jpg" => "image/jpeg",
      "photo.png" => "image/png",
      "clip.mp4"  => "video/mp4",
    }.each do |filename, expected|
      Drar::Fake::Server.run do |server|
        with_temp_file(filename, "file-bytes") do |path|
          attachment = server.client.attach_fulfillment_request_image(10, path)

          call = server.calls.last
          parts = multipart_parts(call.body.not_nil!, call.headers["Content-Type"].not_nil!)
          file = multipart_file_part(parts)
          assert_equal expected, file[:headers]["content-type"], filename
          assert_includes file[:headers]["content-disposition"].not_nil!, %(filename="#{filename}"), filename
          assert_equal expected, attachment["content_type"].as_s, filename
          if expected == "video/mp4"
            refute_empty attachment["download_url"].as_s, filename
          else
            refute_empty attachment["url"].as_s, filename
          end
        end
      end
    end
  end

  def test_attach_fulfillment_request_image_refuses_missing_or_unreadable_files_without_a_request
    Drar::Fake::Server.run do |server|
      missing = File.join(Dir.tempdir, "drarctl-missing-#{Process.pid}-#{Random::Secure.hex(8)}.jpg")
      assert_raises(Drar::Error) { server.client.attach_fulfillment_request_image(10, missing) }
      assert_empty server.calls

      directory = File.join(Dir.tempdir, "drarctl-directory-#{Process.pid}-#{Random::Secure.hex(8)}.jpg")
      Dir.mkdir_p(directory)
      begin
        assert_raises(Drar::Error) { server.client.attach_fulfillment_request_image(10, directory) }
      ensure
        FileUtils.rm_rf(directory)
      end
      assert_empty server.calls
    end
  end

  def test_attach_fulfillment_request_image_refuses_an_empty_file_without_a_request
    Drar::Fake::Server.run do |server|
      with_temp_file("empty.jpg", "") do |path|
        assert_raises(Drar::Error) do
          server.client.attach_fulfillment_request_image(10, path)
        end
      end
      assert_empty server.calls
    end
  end

  def test_attach_fulfillment_request_image_refuses_unsupported_file_types_without_a_request
    Drar::Fake::Server.run do |server|
      {"photo.txt", "document.pdf", "README"}.each do |filename|
        with_temp_file(filename, "not an image") do |path|
          assert_raises(Drar::Error) do
            server.client.attach_fulfillment_request_image(10, path)
          end
        end
      end
      assert_empty server.calls
    end
  end

  def test_attach_fulfillment_request_image_refuses_a_100_mb_file_without_a_request
    Drar::Fake::Server.run do |server|
      with_sparse_file("huge.jpg", 100_u64 * 1024_u64 * 1024_u64) do |path|
        assert_raises(Drar::Error) do
          server.client.attach_fulfillment_request_image(10, path)
        end
      end
      assert_empty server.calls
    end
  end

  def test_attach_fulfillment_request_image_invalidates_cached_fulfillment_requests
    cache_directory = File.join(Dir.tempdir, "drarctl-client-cache-#{Process.pid}-#{Random::Secure.hex(8)}")
    begin
      Drar::Fake::Server.run do |server|
        with_temp_file("photo.jpg", "image-bytes") do |path|
          headers = HTTP::Headers.new
          headers["Cache-Control"] = "max-age=60"
          server.path_headers["/api/fulfillment_requests"] = headers
          api = Drar::Client.new(
            server.api_url,
            Drar::Session.new(access_token: server.access_token),
            cache: Drar::Cache.new(cache_directory, 60.seconds),
          )

          before = api.fulfillment_requests
          before_checks = before.records.first["quality_checks"]?.try(&.as_a?) || [] of JSON::Any
          assert_empty before_checks

          api.attach_fulfillment_request_image(10, path)
          after = api.fulfillment_requests

          assert_equal 2, server.calls.count { |call| call.path == "/api/fulfillment_requests" && call.method == "GET" }
          assert_equal 1, after.records.first["quality_checks"].as_a.size
        end
      end
    ensure
      FileUtils.rm_rf(cache_directory)
    end
  end

  def test_fake_server_attachment_records_start_empty
    Drar::Fake::Server.run do |server|
      assert_empty server.attachment_records
    end
  end

  def test_fake_server_attachment_upload_answers_201_and_creates_an_image_record
    Drar::Fake::Server.run do |server|
      body = multipart_bytes(
        {"record_type" => "FulfillmentRequest", "record_id" => "10", "name" => "quality_checks"},
        {filename: "photo.jpg", content_type: "image/jpeg", body: "image-bytes"},
      )

      response = post_multipart(server, body)

      assert_equal 201, response.status_code
      record = JSON.parse(response.body)
      assert_equal 1, record["id"].as_i
      assert_equal "photo.jpg", record["filename"].as_s
      assert_equal "image/jpeg", record["content_type"].as_s
      assert_equal 11, record["byte_size"].as_i
      ["url", "thumb_url", "medium_url", "landing_url", "big_landing_url"].each do |key|
        refute_empty record[key].as_s, key
      end
      Time.parse_rfc3339(record["created_at"].as_s)

      assert_equal 1, server.attachment_records.size
      assert_equal record.to_json, server.attachment_records.first.to_json
      request = server.fulfillment_request_records.first
      assert_equal "approved", request["state"].as_s
      assert has_quality_check?(request, 1)
    end
  end

  def test_fake_server_attachment_upload_with_a_video_creates_a_download_url
    Drar::Fake::Server.run do |server|
      with_temp_file("clip.mp4", "video-bytes") do |path|
        record = server.client.attach_fulfillment_request_image(10, path)

        assert_equal "video/mp4", record["content_type"].as_s
        refute_empty record["download_url"].as_s
        assert_equal 11, record["byte_size"].as_i
        assert_equal "clip.mp4", record["filename"].as_s
      end
    end
  end

  def test_fake_server_attachment_upload_returns_accepted_or_rejected_request_to_application
    ["accepted", "rejected"].each do |state|
      Drar::Fake::Server.run do |server|
        request = server.fulfillment_request_records.first
        request.as_h["state"] = JSON::Any.new(state)
        request.as_h["updated_at"] = JSON::Any.new("2026-01-01T00:00:00Z")

        with_temp_file("photo.jpg") do |path|
          server.client.attach_fulfillment_request_image(10, path)
        end

        assert_equal "application", request["state"].as_s, state
        refute_equal "2026-01-01T00:00:00Z", request["updated_at"].as_s, state
        Time.parse_rfc3339(request["updated_at"].as_s)
      end
    end
  end

  def test_fake_server_attachment_upload_for_an_unknown_request_is_404
    Drar::Fake::Server.run do |server|
      with_temp_file("photo.jpg") do |path|
        error = assert_raises(Drar::ClientError) do
          server.client.attach_fulfillment_request_image(999, path)
        end

        assert_equal 404, error.response.try(&.status_code)
        assert_match "Not Found", error.message.to_s
      end
      assert_empty server.attachment_records
    end
  end

  def test_fake_server_attachment_upload_without_a_file_is_422
    Drar::Fake::Server.run do |server|
      body = multipart_bytes(
        {"record_type" => "FulfillmentRequest", "record_id" => "10", "name" => "quality_checks"},
      )

      response = post_multipart(server, body)

      assert_attachment_field_error(response, "base", "no_file", "No file provided")
      assert_empty server.attachment_records
    end
  end

  def test_fake_server_attachment_upload_with_an_unsupported_content_type_is_422
    Drar::Fake::Server.run do |server|
      body = multipart_bytes(
        {"record_type" => "FulfillmentRequest", "record_id" => "10", "name" => "quality_checks"},
        {filename: "document.pdf", content_type: "application/pdf", body: "%PDF"},
      )

      response = post_multipart(server, body)

      assert_attachment_field_error(response, "quality_checks", "content_type_invalid")
      assert_empty server.attachment_records
    end
  end

  def test_fake_server_attachment_upload_rejects_an_unknown_record_type_or_name
    Drar::Fake::Server.run do |server|
      file = {filename: "photo.jpg", content_type: "image/jpeg", body: "image-bytes"}

      response = post_multipart(server, multipart_bytes({
        "record_type" => "UnknownRecord",
        "record_id"   => "10",
        "name"        => "quality_checks",
      }, file))
      assert_equal 422, response.status_code
      fields = JSON.parse(response.body)["error"]["fields"].as_h
      assert fields.has_key?("record_type"), "expected a record_type field error"

      response = post_multipart(server, multipart_bytes({
        "record_type" => "FulfillmentRequest",
        "record_id"   => "10",
        "name"        => "unknown_name",
      }, file))
      assert_equal 422, response.status_code
      fields = JSON.parse(response.body)["error"]["fields"].as_h
      assert fields.has_key?("name"), "expected a name field error"
      assert_empty server.attachment_records
    end
  end

  def test_fake_server_delete_attachment_removes_it_from_records_and_quality_checks
    Drar::Fake::Server.run do |server|
      with_temp_file("photo.jpg") do |path|
        attachment = server.client.attach_fulfillment_request_image(10, path)
        id = attachment["id"].as_i
        request = server.fulfillment_request_records.first
        assert has_quality_check?(request, id)

        deleted = server.client.delete_attachment(id)

        assert_equal true, deleted["success"].as_bool
        assert_equal "Success", deleted["message"].as_s
        assert_empty server.attachment_records
        refute has_quality_check?(request, id)
      end
    end
  end

  def test_delete_attachment_sends_delete_and_returns_the_json
    [31, "31"].each do |id|
      Drar::Fake::Server.run do |server|
        record = JSON.parse(%({"id": 31, "filename": "photo.jpg", "content_type": "image/jpeg", "byte_size": 3, "url": "https://files.example.test/31/photo.jpg", "created_at": "2026-12-01T10:00:00Z"}))
        server.attachment_records << record
        request = server.fulfillment_request_records.first
        request.as_h["quality_checks"] = JSON.parse("[#{record.to_json}]")

        deleted = server.client.delete_attachment(id)

        assert_equal true, deleted["success"].as_bool
        assert_equal "Success", deleted["message"].as_s
        assert_equal 1, server.calls.size
        call = server.calls.last
        assert_equal "DELETE", call.method
        assert_equal "/api/attachments/31", call.path
        assert_equal "Bearer #{server.access_token}", call.headers["Authorization"]?
        assert_equal "application/json", call.headers["Accept"]?
        assert_empty server.attachment_records
        assert_empty request["quality_checks"].as_a
      end
    end
  end

  def test_delete_attachment_of_an_unknown_id_raises_client_error
    Drar::Fake::Server.run do |server|
      error = assert_raises(Drar::ClientError) { server.client.delete_attachment(999) }

      assert_equal 404, error.response.try(&.status_code)
      assert_match "Not Found", error.message.to_s
      assert_equal "/api/attachments/999", server.calls.last.path
    end
  end

  def test_delete_attachment_falls_back_to_success_on_an_empty_or_non_json_body
    ["", "not json"].each do |body|
      Drar::Fake::Server.run do |server|
        server.path_failures["/api/attachments/31"] = {HTTP::Status::OK, body}

        deleted = server.client.delete_attachment(31)

        assert_equal true, deleted["success"].as_bool
        assert_equal "DELETE", server.calls.last.method
        assert_equal "/api/attachments/31", server.calls.last.path
      end
    end
  end

  private def assert_update_fulfillment_report_field_error(
    fields : Hash(String, _),
    field : String,
    code : String,
    message : String,
  ) : Nil
    Drar::Fake::Server.run do |server|
      error = assert_raises(Drar::ClientError) do
        server.client.update_fulfillment_report(20, fields)
      end

      assert_instance_of Drar::ClientError, error
      assert_equal 422, error.response.try(&.status_code)
      body = JSON.parse(error.response.not_nil!.body)
      entry = body["error"]["fields"][field].as_a.first
      assert_equal code, entry["code"].as_s, "#{field} code"
      assert_equal message, entry["message"].as_s, "#{field} message"
    end
  end

  def test_update_fulfillment_report_puts_the_given_fields_with_json_types
    Drar::Fake::Server.run do |server|
      updated = server.client.update_fulfillment_report(20, {
        "ttn"                         => "20450000000001",
        "shipping_method"             => "personal",
        "quantity_sent"               => 5,
        "fulfillment_request_comment" => "Looks good",
      })

      call = server.calls.last
      assert_equal "PUT", call.method
      assert_equal "/api/fulfillment_reports/20", call.path
      assert_equal "Bearer fake-access-token", call.headers["Authorization"]?
      body = JSON.parse(call.body.not_nil!)
      assert_equal %w[fulfillment_request_comment quantity_sent shipping_method ttn], body.as_h.keys.sort!
      assert_equal "20450000000001", body["ttn"].as_s
      assert_equal "personal", body["shipping_method"].as_s
      assert_equal 5, body["quantity_sent"].as_i
      assert_equal "Looks good", body["fulfillment_request_comment"].as_s

      assert_equal 20, updated["id"].as_i
      assert_equal "20450000000001", updated["ttn"].as_s
      assert_equal "personal", updated["shipping_method"].as_s
      assert_equal 5, updated["quantity_sent"].as_i
      assert_equal "Looks good", updated["fulfillment_request_comment"].as_s
    end
  end

  def test_update_fulfillment_report_sends_only_the_supplied_fields
    Drar::Fake::Server.run do |server|
      updated = server.client.update_fulfillment_report(20, {"ttn" => "20450000000001"})

      call = server.calls.last
      assert_equal "PUT", call.method
      assert_equal "/api/fulfillment_reports/20", call.path
      body = JSON.parse(call.body.not_nil!)
      assert_equal ["ttn"], body.as_h.keys
      assert_equal "20450000000001", body["ttn"].as_s

      assert_equal "20450000000001", updated["ttn"].as_s
      assert_equal 2, updated["quantity_sent"].as_i
      assert_equal "np", updated["shipping_method"].as_s
      stored = server.fulfillment_report_records.first
      assert_equal "20450000000001", stored["ttn"].as_s
      assert_equal 2, stored["quantity_sent"].as_i
      assert_equal "np", stored["shipping_method"].as_s
    end
  end

  def test_update_fulfillment_report_accepts_a_string_id
    Drar::Fake::Server.run do |server|
      updated = server.client.update_fulfillment_report("20", {"quantity_sent" => 5})

      assert_equal "PUT", server.calls.last.method
      assert_equal "/api/fulfillment_reports/20", server.calls.last.path
      assert_equal 5, updated["quantity_sent"].as_i
    end
  end

  def test_update_fulfillment_report_accepts_keyword_fields
    Drar::Fake::Server.run do |server|
      updated = server.client.update_fulfillment_report(
        20,
        ttn: "20450000000001",
        shipping_method: "datn",
        quantity_sent: 5,
        fulfillment_request_comment: "Looks good",
      )

      call = server.calls.last
      assert_equal "PUT", call.method
      assert_equal "/api/fulfillment_reports/20", call.path
      assert_equal "Bearer fake-access-token", call.headers["Authorization"]?
      body = JSON.parse(call.body.not_nil!)
      assert_equal %w[fulfillment_request_comment quantity_sent shipping_method ttn], body.as_h.keys.sort!
      assert_equal "20450000000001", body["ttn"].as_s
      assert_equal "datn", body["shipping_method"].as_s
      assert_equal 5, body["quantity_sent"].as_i
      assert_equal "Looks good", body["fulfillment_request_comment"].as_s

      assert_equal "20450000000001", updated["ttn"].as_s
      assert_equal "datn", updated["shipping_method"].as_s
      assert_equal 5, updated["quantity_sent"].as_i
      assert_equal "Looks good", updated["fulfillment_request_comment"].as_s
    end
  end

  def test_fake_server_updates_a_fulfillment_report_and_returns_200
    Drar::Fake::Server.run do |server|
      response = server.client.auth_request(
        "PUT",
        "/api/fulfillment_reports/20",
        json: %({"quantity_sent":7,"fulfillment_request_comment":"Updated"}),
      )

      assert_equal 200, response.status_code
      updated = JSON.parse(response.body)
      assert_equal 20, updated["id"].as_i
      assert_equal 7, updated["quantity_sent"].as_i
      assert_equal "Updated", updated["fulfillment_request_comment"].as_s
      assert_equal "20450000000000", updated["ttn"].as_s
      assert_equal "np", updated["shipping_method"].as_s
      assert_equal "2026-11-30T12:00:00Z", updated["created_at"].as_s

      stored = server.fulfillment_report_records.first
      assert_equal 7, stored["quantity_sent"].as_i
      assert_equal "Updated", stored["fulfillment_request_comment"].as_s
      assert_equal "20450000000000", stored["ttn"].as_s
      assert_equal "np", stored["shipping_method"].as_s
    end
  end

  def test_update_fulfillment_report_rejects_invalid_ttn_characters
    ["bad!", "abc#def"].each do |ttn|
      assert_update_fulfillment_report_field_error(
        {"ttn" => ttn},
        "ttn",
        "invalid",
        "is not valid",
      )
    end
  end

  def test_update_fulfillment_report_rejects_a_non_string_ttn
    assert_update_fulfillment_report_field_error({"ttn" => 123}, "ttn", "invalid", "is not valid")
  end

  def test_fake_server_update_fulfillment_report_accepts_valid_ttn_characters
    ["Chrachatik, Ukraine", "Чрахатик", "a_b+c(d)@e,f. 1-2"].each do |ttn|
      Drar::Fake::Server.run do |server|
        updated = server.client.update_fulfillment_report(20, {
          "ttn"             => ttn,
          "shipping_method" => "personal",
        })

        assert_equal ttn, updated["ttn"].as_s, ttn
        assert_equal ttn, server.fulfillment_report_records.first["ttn"].as_s, ttn
      end
    end
  end

  def test_update_fulfillment_report_accepts_every_shipping_method
    [
      "unknown", "np", "datn", "personal", "meest", "ukrposhta",
      "globalpost", "dhl", "dpd", "fedex", "ups", "in_post",
    ].each do |shipping_method|
      Drar::Fake::Server.run do |server|
        updated = server.client.update_fulfillment_report(20, {"shipping_method" => shipping_method})

        assert_equal shipping_method, updated["shipping_method"].as_s, shipping_method
        assert_equal shipping_method, server.fulfillment_report_records.first["shipping_method"].as_s, shipping_method
      end
    end
  end

  def test_update_fulfillment_report_rejects_an_unknown_shipping_method
    ["pickup", "", "NP"].each do |shipping_method|
      assert_update_fulfillment_report_field_error(
        {"shipping_method" => shipping_method},
        "shipping_method",
        "values",
        "does not have a valid value",
      )
    end
  end

  def test_update_fulfillment_report_accepts_quantity_bounds
    [1, 100000].each do |quantity|
      Drar::Fake::Server.run do |server|
        updated = server.client.update_fulfillment_report(20, {"quantity_sent" => quantity})

        assert_equal quantity, updated["quantity_sent"].as_i, quantity.to_s
        assert_equal quantity, server.fulfillment_report_records.first["quantity_sent"].as_i, quantity.to_s
      end
    end
  end

  def test_update_fulfillment_report_rejects_non_integer_quantities
    ["abc", 1.5].each do |quantity|
      assert_update_fulfillment_report_field_error(
        {"quantity_sent" => quantity},
        "quantity_sent",
        "invalid",
        "is not a number",
      )
    end
  end

  def test_update_fulfillment_report_rejects_quantities_out_of_range
    [-1, 0].each do |quantity|
      assert_update_fulfillment_report_field_error(
        {"quantity_sent" => quantity},
        "quantity_sent",
        "greater_than",
        "must be greater than 0",
      )
    end

    assert_update_fulfillment_report_field_error(
      {"quantity_sent" => 100001},
      "quantity_sent",
      "less_than_or_equal_to",
      "must be less than or equal to 100000",
    )
  end

  def test_update_fulfillment_report_rejects_a_non_string_comment
    assert_update_fulfillment_report_field_error(
      {"fulfillment_request_comment" => 123},
      "fulfillment_request_comment",
      "invalid",
      "is not valid",
    )
  end

  def test_update_fulfillment_report_rejects_a_too_long_comment
    assert_update_fulfillment_report_field_error(
      {"fulfillment_request_comment" => "a" * 2001},
      "fulfillment_request_comment",
      "too_long",
      "is too long (maximum is 2000 characters)",
    )
  end

  def test_update_fulfillment_report_accepts_a_2000_character_comment
    Drar::Fake::Server.run do |server|
      comment = "a" * 2000

      updated = server.client.update_fulfillment_report(20, fulfillment_request_comment: comment)

      assert_equal comment, updated["fulfillment_request_comment"].as_s
      assert_equal comment, server.fulfillment_report_records.first["fulfillment_request_comment"].as_s
    end
  end

  def test_update_fulfillment_report_of_an_unknown_id_raises_client_error
    Drar::Fake::Server.run do |server|
      before = server.fulfillment_report_records.first.to_json
      error = assert_raises(Drar::ClientError) do
        server.client.update_fulfillment_report(999, {"ttn" => "20450000000001"})
      end

      assert_instance_of Drar::ClientError, error
      assert_equal 404, error.response.try(&.status_code)
      assert_match "unknown record", error.message.to_s
      assert_equal "PUT", server.calls.last.method
      assert_equal "/api/fulfillment_reports/999", server.calls.last.path
      assert_equal before, server.fulfillment_report_records.first.to_json
    end
  end

  def test_fake_server_update_fulfillment_report_uppercases_an_alphanumeric_ttn
    Drar::Fake::Server.run do |server|
      updated = server.client.update_fulfillment_report(20, {"ttn" => "abc123"})

      assert_equal "ABC123", updated["ttn"].as_s
      assert_equal "ABC123", server.fulfillment_report_records.first["ttn"].as_s
    end
  end

  def test_fake_server_update_fulfillment_report_trims_and_strips_an_np_ttn
    Drar::Fake::Server.run do |server|
      updated = server.client.update_fulfillment_report(20, {
        "ttn"             => "   23 1231 1233 1234   ",
        "shipping_method" => "np",
      })

      assert_equal "23123112331234", updated["ttn"].as_s
      assert_equal "23123112331234", server.fulfillment_report_records.first["ttn"].as_s
    end
  end

  def test_fake_server_update_fulfillment_report_strips_dots_and_hyphens_from_an_np_ttn
    Drar::Fake::Server.run do |server|
      updated = server.client.update_fulfillment_report(20, {
        "ttn"             => "  AB-CD.EF 12  ",
        "shipping_method" => "np",
      })

      assert_equal "ABCDEF12", updated["ttn"].as_s
      assert_equal "ABCDEF12", server.fulfillment_report_records.first["ttn"].as_s
    end
  end

  def test_fake_server_update_fulfillment_report_keeps_spaces_in_a_personal_ttn
    Drar::Fake::Server.run do |server|
      updated = server.client.update_fulfillment_report(20, {
        "ttn"             => "   23 1231 1233 1234   ",
        "shipping_method" => "personal",
      })

      assert_equal "23 1231 1233 1234", updated["ttn"].as_s
      assert_equal "23 1231 1233 1234", server.fulfillment_report_records.first["ttn"].as_s
    end
  end

  def test_fake_server_update_fulfillment_report_resets_ttn_status_when_ttn_changes
    Drar::Fake::Server.run do |server|
      server.fulfillment_report_records.clear
      server.fulfillment_report_records << JSON.parse(
        %({"id": 20, "request": {"id": 1}, "quantity_sent": 2, "ttn": "20450000000000", "ttn_status": "delivered", "shipping_method": "np", "created_at": "2026-11-30T12:00:00Z"}),
      )

      updated = server.client.update_fulfillment_report(20, {"ttn" => "20450000000001"})

      assert_equal "untracked", updated["ttn_status"].as_s
      assert_equal "untracked", server.fulfillment_report_records.first["ttn_status"].as_s
    end
  end

  def test_fake_server_update_fulfillment_report_strips_a_personal_ttn_when_shipping_method_becomes_np
    Drar::Fake::Server.run do |server|
      server.fulfillment_report_records.clear
      server.fulfillment_report_records << JSON.parse(
        %({"id": 20, "request": {"id": 1}, "quantity_sent": 2, "ttn": "23 1231 1233 1234", "ttn_status": "arrived", "shipping_method": "personal", "created_at": "2026-11-30T12:00:00Z"}),
      )

      updated = server.client.update_fulfillment_report(20, {"shipping_method" => "np"})

      assert_equal "23123112331234", updated["ttn"].as_s
      assert_equal "untracked", updated["ttn_status"].as_s
      stored = server.fulfillment_report_records.first
      assert_equal "23123112331234", stored["ttn"].as_s
      assert_equal "untracked", stored["ttn_status"].as_s
    end
  end

  private def has_report_image?(record : JSON::Any, attachment_id : Int32) : Bool
    images = record["images"]?.try(&.as_a?) || [] of JSON::Any
    images.any? { |entry| entry["id"]?.try(&.as_i?) == attachment_id }
  end

  def test_attach_fulfillment_report_image_posts_multipart_fields_and_file
    Drar::Fake::Server.run do |server|
      with_temp_file("photo.jpg", "image-bytes") do |path|
        attachment = server.client.attach_fulfillment_report_image(20, path)

        assert_equal 1, attachment["id"].as_i
        assert_equal "photo.jpg", attachment["filename"].as_s
        assert_equal "image/jpeg", attachment["content_type"].as_s
        assert_equal 11, attachment["byte_size"].as_i
        ["url", "thumb_url", "medium_url", "landing_url", "big_landing_url"].each do |key|
          refute_empty attachment[key].as_s, key
        end
        refute attachment.as_h.has_key?("download_url")
        Time.parse_rfc3339(attachment["created_at"].as_s)

        assert_equal 1, server.calls.size
        call = server.calls.last
        assert_equal "POST", call.method
        assert_equal "/api/attachments", call.path
        assert_equal "Bearer #{server.access_token}", call.headers["Authorization"]?
        assert_equal "application/json", call.headers["Accept"]?
        content_type = call.headers["Content-Type"]?
        refute_nil content_type
        assert content_type.not_nil!.starts_with?("multipart/form-data; boundary=")

        parts = multipart_parts(call.body.not_nil!, content_type.not_nil!)
        assert_equal "FulfillmentReport", multipart_field(parts, "record_type")[:body]
        assert_equal "20", multipart_field(parts, "record_id")[:body]
        assert_equal "images", multipart_field(parts, "name")[:body]

        file = multipart_file_part(parts)
        assert_includes file[:headers]["content-disposition"].not_nil!, %(filename="photo.jpg")
        assert_equal "image/jpeg", file[:headers]["content-type"]
        assert_equal "image-bytes", file[:body]
      end
    end
  end

  def test_attach_fulfillment_report_image_accepts_a_string_id
    Drar::Fake::Server.run do |server|
      with_temp_file("photo.png", "png-bytes") do |path|
        server.client.attach_fulfillment_report_image("20", path)

        call = server.calls.last
        parts = multipart_parts(call.body.not_nil!, call.headers["Content-Type"].not_nil!)
        assert_equal "20", multipart_field(parts, "record_id")[:body]
        assert_equal "FulfillmentReport", multipart_field(parts, "record_type")[:body]
        assert_equal "images", multipart_field(parts, "name")[:body]
      end
    end
  end

  def test_attach_fulfillment_report_image_maps_image_extensions_to_content_types
    {
      "photo.avif" => "image/avif",
      "photo.bmp"  => "image/bmp",
      "photo.gif"  => "image/gif",
      "photo.heic" => "image/heic",
      "photo.heif" => "image/heif",
      "photo.ico"  => "image/vnd.microsoft.icon",
      "photo.jpeg" => "image/jpeg",
      "photo.jpg"  => "image/jpeg",
      "photo.png"  => "image/png",
      "photo.svg"  => "image/svg+xml",
      "photo.tif"  => "image/tiff",
      "photo.tiff" => "image/tiff",
      "photo.webp" => "image/webp",
    }.each do |filename, expected|
      Drar::Fake::Server.run do |server|
        with_temp_file(filename, "file-bytes") do |path|
          attachment = server.client.attach_fulfillment_report_image(20, path)

          call = server.calls.last
          parts = multipart_parts(call.body.not_nil!, call.headers["Content-Type"].not_nil!)
          file = multipart_file_part(parts)
          assert_equal expected, file[:headers]["content-type"], filename
          assert_includes file[:headers]["content-disposition"].not_nil!, %(filename="#{filename}"), filename
          assert_equal expected, attachment["content_type"].as_s, filename
          refute_empty attachment["url"].as_s, filename
          refute attachment.as_h.has_key?("download_url"), filename
        end
      end
    end
  end

  def test_attach_fulfillment_report_image_refuses_missing_or_unreadable_files_without_a_request
    Drar::Fake::Server.run do |server|
      missing = File.join(Dir.tempdir, "drarctl-report-missing-#{Process.pid}-#{Random::Secure.hex(8)}.jpg")
      assert_raises(Drar::Error) { server.client.attach_fulfillment_report_image(20, missing) }
      assert_empty server.calls

      directory = File.join(Dir.tempdir, "drarctl-report-directory-#{Process.pid}-#{Random::Secure.hex(8)}.jpg")
      Dir.mkdir_p(directory)
      begin
        assert_raises(Drar::Error) { server.client.attach_fulfillment_report_image(20, directory) }
      ensure
        FileUtils.rm_rf(directory)
      end
      assert_empty server.calls
    end
  end

  def test_attach_fulfillment_report_image_refuses_an_empty_file_without_a_request
    Drar::Fake::Server.run do |server|
      with_temp_file("empty.jpg", "") do |path|
        assert_raises(Drar::Error) do
          server.client.attach_fulfillment_report_image(20, path)
        end
      end
      assert_empty server.calls
    end
  end

  def test_attach_fulfillment_report_image_refuses_unsupported_file_types_without_a_request
    Drar::Fake::Server.run do |server|
      {"photo.txt", "document.pdf", "README"}.each do |filename|
        with_temp_file(filename, "not an image") do |path|
          assert_raises(Drar::Error) do
            server.client.attach_fulfillment_report_image(20, path)
          end
        end
      end
      assert_empty server.calls
    end
  end

  def test_attach_fulfillment_report_image_refuses_non_image_media_without_a_request
    Drar::Fake::Server.run do |server|
      {"clip.mp4", "clip.webm", "clip.weba"}.each do |filename|
        with_temp_file(filename, "media-bytes") do |path|
          assert_raises(Drar::Error) do
            server.client.attach_fulfillment_report_image(20, path)
          end
        end
      end
      assert_empty server.calls
    end
  end

  def test_attach_fulfillment_report_image_refuses_a_100_mb_file_without_a_request
    Drar::Fake::Server.run do |server|
      [100_u64 * 1024_u64 * 1024_u64, 100_u64 * 1024_u64 * 1024_u64 + 1_u64].each do |size|
        with_sparse_file("huge.jpg", size) do |path|
          assert_raises(Drar::Error) do
            server.client.attach_fulfillment_report_image(20, path)
          end
        end
        assert_empty server.calls
      end
    end
  end

  def test_attach_fulfillment_report_image_invalidates_cached_fulfillment_reports
    cache_directory = File.join(Dir.tempdir, "drarctl-client-cache-#{Process.pid}-#{Random::Secure.hex(8)}")
    begin
      Drar::Fake::Server.run do |server|
        with_temp_file("photo.jpg", "image-bytes") do |path|
          headers = HTTP::Headers.new
          headers["Cache-Control"] = "max-age=60"
          server.path_headers["/api/fulfillment_requests"] = headers
          server.path_headers["/api/fulfillment_reports"] = headers
          api = Drar::Client.new(
            server.api_url,
            Drar::Session.new(access_token: server.access_token),
            cache: Drar::Cache.new(cache_directory, 60.seconds),
          )

          before_requests = api.fulfillment_requests
          assert_equal 1, before_requests.records.size
          before_reports = api.fulfillment_reports
          before_images = before_reports.records.first["images"]?.try(&.as_a?) || [] of JSON::Any
          assert_empty before_images

          api.attach_fulfillment_report_image(20, path)
          after_requests = api.fulfillment_requests
          after_reports = api.fulfillment_reports

          assert_equal 2, server.calls.count { |call| call.path == "/api/fulfillment_requests" && call.method == "GET" }
          assert_equal 2, server.calls.count { |call| call.path == "/api/fulfillment_reports" && call.method == "GET" }
          assert_equal 1, after_requests.records.size
          assert_equal 1, after_reports.records.first["images"].as_a.size
        end
      end
    ensure
      FileUtils.rm_rf(cache_directory)
    end
  end

  def test_delete_attachment_invalidates_cached_fulfillment_requests_and_fulfillment_reports
    cache_directory = File.join(Dir.tempdir, "drarctl-client-cache-#{Process.pid}-#{Random::Secure.hex(8)}")
    begin
      Drar::Fake::Server.run do |server|
        record = JSON.parse(%({"id": 31, "filename": "photo.jpg", "content_type": "image/jpeg", "byte_size": 3, "url": "https://files.example.test/31/photo.jpg", "created_at": "2026-12-01T10:00:00Z"}))
        server.attachment_records << record
        request = server.fulfillment_request_records.first
        request.as_h["quality_checks"] = JSON.parse("[#{record.to_json}]")
        report = server.fulfillment_report_records.first
        report.as_h["images"] = JSON.parse("[#{record.to_json}]")

        headers = HTTP::Headers.new
        headers["Cache-Control"] = "max-age=60"
        server.path_headers["/api/fulfillment_requests"] = headers
        server.path_headers["/api/fulfillment_reports"] = headers
        api = Drar::Client.new(
          server.api_url,
          Drar::Session.new(access_token: server.access_token),
          cache: Drar::Cache.new(cache_directory, 60.seconds),
        )

        before_requests = api.fulfillment_requests
        before_reports = api.fulfillment_reports
        assert_equal 1, before_requests.records.first["quality_checks"].as_a.size
        assert_equal 1, before_reports.records.first["images"].as_a.size

        deleted = api.delete_attachment(31)
        assert_equal true, deleted["success"].as_bool

        after_requests = api.fulfillment_requests
        after_reports = api.fulfillment_reports

        assert_equal 2, server.calls.count { |call| call.path == "/api/fulfillment_requests" && call.method == "GET" }
        assert_equal 2, server.calls.count { |call| call.path == "/api/fulfillment_reports" && call.method == "GET" }
        assert_empty after_requests.records.first["quality_checks"].as_a
        assert_empty after_reports.records.first["images"].as_a
      end
    ensure
      FileUtils.rm_rf(cache_directory)
    end
  end

  def test_fake_server_report_attachment_upload_answers_201_and_creates_an_image_record
    Drar::Fake::Server.run do |server|
      body = multipart_bytes(
        {"record_type" => "FulfillmentReport", "record_id" => "20", "name" => "images"},
        {filename: "photo.jpg", content_type: "image/jpeg", body: "image-bytes"},
      )

      response = post_multipart(server, body)

      assert_equal 201, response.status_code
      record = JSON.parse(response.body)
      assert_equal 1, record["id"].as_i
      assert_equal "photo.jpg", record["filename"].as_s
      assert_equal "image/jpeg", record["content_type"].as_s
      assert_equal 11, record["byte_size"].as_i
      ["url", "thumb_url", "medium_url", "landing_url", "big_landing_url"].each do |key|
        refute_empty record[key].as_s, key
      end
      refute record.as_h.has_key?("download_url")
      Time.parse_rfc3339(record["created_at"].as_s)

      assert_equal 1, server.attachment_records.size
      assert_equal record.to_json, server.attachment_records.first.to_json
      report = server.fulfillment_report_records.first
      assert_equal 20, report["id"].as_i
      assert has_report_image?(report, 1)
      assert_equal record.to_json, report["images"].as_a.first.to_json
    end
  end

  def test_fake_server_report_attachment_upload_rejects_a_video
    Drar::Fake::Server.run do |server|
      body = multipart_bytes(
        {"record_type" => "FulfillmentReport", "record_id" => "20", "name" => "images"},
        {filename: "clip.mp4", content_type: "video/mp4", body: "video-bytes"},
      )

      response = post_multipart(server, body)

      assert_attachment_field_error(response, "images", "content_type_invalid")
      assert_empty server.attachment_records
      images = server.fulfillment_report_records.first["images"]?.try(&.as_a?) || [] of JSON::Any
      assert_empty images
    end
  end

  def test_fake_server_report_attachment_upload_without_a_file_is_422
    Drar::Fake::Server.run do |server|
      body = multipart_bytes(
        {"record_type" => "FulfillmentReport", "record_id" => "20", "name" => "images"},
      )

      response = post_multipart(server, body)

      assert_attachment_field_error(response, "base", "no_file", "No file provided")
      assert_empty server.attachment_records
    end
  end

  def test_fake_server_report_attachment_upload_for_an_unknown_report_is_404
    Drar::Fake::Server.run do |server|
      body = multipart_bytes(
        {"record_type" => "FulfillmentReport", "record_id" => "999", "name" => "images"},
        {filename: "photo.jpg", content_type: "image/jpeg", body: "image-bytes"},
      )

      response = post_multipart(server, body)

      assert_equal 404, response.status_code
      parsed = JSON.parse(response.body)
      assert_equal "not_found", parsed["error"]["code"].as_s
      assert_equal "Not Found", parsed["error"]["message"].as_s
      assert_empty server.attachment_records
    end
  end

  def test_fake_server_report_attachment_upload_rejects_unknown_type_wrong_name_or_invalid_id
    Drar::Fake::Server.run do |server|
      file = {filename: "photo.jpg", content_type: "image/jpeg", body: "image-bytes"}

      response = post_multipart(server, multipart_bytes({
        "record_type" => "UnknownRecord",
        "record_id"   => "20",
        "name"        => "images",
      }, file))
      assert_equal 422, response.status_code
      fields = JSON.parse(response.body)["error"]["fields"].as_h
      assert fields.has_key?("record_type"), "expected a record_type field error"

      response = post_multipart(server, multipart_bytes({
        "record_type" => "FulfillmentReport",
        "record_id"   => "20",
        "name"        => "quality_checks",
      }, file))
      assert_equal 422, response.status_code
      fields = JSON.parse(response.body)["error"]["fields"].as_h
      assert fields.has_key?("name"), "expected a name field error"

      response = post_multipart(server, multipart_bytes({
        "record_type" => "FulfillmentReport",
        "record_id"   => "abc",
        "name"        => "images",
      }, file))
      assert_equal 422, response.status_code
      fields = JSON.parse(response.body)["error"]["fields"].as_h
      assert fields.has_key?("record_id"), "expected a record_id field error"

      assert_empty server.attachment_records
    end
  end

  def test_fake_server_delete_attachment_removes_it_from_records_and_report_images
    Drar::Fake::Server.run do |server|
      with_temp_file("photo.jpg") do |path|
        attachment = server.client.attach_fulfillment_report_image(20, path)
        id = attachment["id"].as_i
        report = server.fulfillment_report_records.first
        assert has_report_image?(report, id)

        deleted = server.client.delete_attachment(id)

        assert_equal true, deleted["success"].as_bool
        assert_equal "Success", deleted["message"].as_s
        assert_empty server.attachment_records
        refute has_report_image?(report, id)
      end
    end
  end

  def test_fake_server_report_attachment_upload_works_on_a_newly_created_fulfillment_report
    Drar::Fake::Server.run do |server|
      created = server.client.create_fulfillment_report({
        "fulfillment_request_id" => 10,
        "quantity_sent"          => 5,
      })
      report_id = created["id"].as_i
      assert_equal 21, report_id

      with_temp_file("photo.jpg") do |path|
        attachment = server.client.attach_fulfillment_report_image(report_id, path)

        assert_equal 1, attachment["id"].as_i
        report = server.fulfillment_report_records.find { |entry| entry["id"].as_i == report_id }
        refute_nil report
        assert has_report_image?(report.not_nil!, 1)
      end
    end
  end
end
