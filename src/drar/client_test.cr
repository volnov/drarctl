require "json"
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
end
