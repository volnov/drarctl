require "log"
require "minitest/autorun"

require "../drar"
require "./fake"
require "./fake/tls_server"

Log.setup(:none)

# :nodoc:
class ClientTest < Minitest::Test
  def device_code_flow(server : Drar::Fake::Server) : Drar::DeviceCode
    server.client.start_device_flow(Drar::Fake::Server::CLIENT_ID, Drar::DEFAULT_SCOPE)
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

  def test_refresh_against_an_unreachable_api_clears_the_session
    session = Drar::Session.new(
      access_token: "stale-access",
      refresh_token: "refresh-42",
      client_id: Drar::Fake::Server::CLIENT_ID,
    )
    client = Drar::Client.new("http://127.0.0.1:1", session)

    error = assert_raises(Drar::MissingCredentialError) { client.refresh! }

    assert_match "drarctl auth login", error.message.to_s
    assert_nil session.access_token
    assert_nil session.refresh_token
    assert_nil session.client_id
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
end
