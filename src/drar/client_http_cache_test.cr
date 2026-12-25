require "file_utils"
require "http/client"
require "json"
require "minitest/autorun"
require "random/secure"

require "./cache"
require "./client"
require "./fake"
require "./session"

# :nodoc:
class ClientHttpCacheTest < Minitest::Test
  @directory : String = ""

  def setup
    @directory = File.join(Dir.tempdir, "drarctl-client-http-cache-test-#{Process.pid}-#{Random::Secure.hex(8)}")
  end

  def teardown
    FileUtils.rm_rf(@directory)
  end

  private def cache(ttl : Time::Span = Drar::Cache::DEFAULT_TTL) : Drar::Cache
    Drar::Cache.new(@directory, ttl)
  end

  private def client(server : Drar::Fake::Server, cache : Drar::Cache? = nil) : Drar::Client
    Drar::Client.new(
      server.api_url,
      Drar::Session.new(access_token: server.access_token),
      cache: cache,
    )
  end

  private def calls(server : Drar::Fake::Server, path : String, method : String? = nil) : Int32
    server.calls.count { |call| call.path == path && (method.nil? || call.method == method) }
  end

  private def headers(**values : String) : HTTP::Headers
    headers = HTTP::Headers.new
    values.each { |name, value| headers[name.to_s.tr("_", "-")] = value }
    headers
  end

  private def cache_control(value : String) : HTTP::Headers
    headers(cache_control: value)
  end

  private def models(server : Drar::Fake::Server, cache : Drar::Cache, filters : Hash(String, String)) : Drar::Page
    client(server, cache).printer_models(filters: filters)
  end

  # The cache files the run wrote, wherever the cache keeps them.
  private def cache_files : Array(String)
    Dir.glob(File.join(@directory, "**", "*")).select { |path| File.file?(path) }
  end

  # --- The cache key -------------------------------------------------------

  def test_query_parameters_in_another_order_share_one_entry
    Drar::Fake::Server.run do |server|
      server.path_headers[Drar::Client::PRINTER_MODELS_PATH] = cache_control("max-age=60")
      shared = cache

      first = models(server, shared, {"q" => "MK", "manufacturer" => "1"})
      second = models(server, shared, {"manufacturer" => "1", "q" => "MK"})

      assert_equal first.records.map(&.to_json), second.records.map(&.to_json)
      assert_equal 1, calls(server, Drar::Client::PRINTER_MODELS_PATH)
    end
  end

  def test_a_different_query_value_uses_another_entry
    Drar::Fake::Server.run do |server|
      server.path_headers[Drar::Client::PRINTER_MODELS_PATH] = cache_control("max-age=60")
      shared = cache

      models(server, shared, {"q" => "MK"})
      models(server, shared, {"q" => "Mars"})
      models(server, shared, {"q" => "Mars"})

      assert_equal 2, calls(server, Drar::Client::PRINTER_MODELS_PATH)
    end
  end

  def test_the_api_url_is_normalized_for_the_http_cache_key
    Drar::Fake::Server.run do |server|
      server.path_headers[Drar::Client::REQUESTS_PATH] = cache_control("max-age=60")
      shared = cache

      first = client(server, shared).requests
      second = Drar::Client.new(
        "#{server.api_url}/",
        Drar::Session.new(access_token: server.access_token),
        cache: shared,
      ).requests

      assert_equal first.records.map(&.to_json), second.records.map(&.to_json)
      assert_equal 1, calls(server, Drar::Client::REQUESTS_PATH)
    end
  end

  def test_an_entry_from_another_api_origin_is_not_reused
    Drar::Fake::Server.run do |prusa|
      Drar::Fake::Server.run do |elegoo|
        prusa.request_records.clear
        prusa.request_records << JSON.parse(%({"id": 1, "product": {"name_uk": "Prusa"}}))
        elegoo.request_records.clear
        elegoo.request_records << JSON.parse(%({"id": 2, "product": {"name_uk": "Elegoo"}}))
        prusa.path_headers[Drar::Client::REQUESTS_PATH] = cache_control("max-age=60")
        elegoo.path_headers[Drar::Client::REQUESTS_PATH] = cache_control("max-age=60")
        shared = cache

        first = client(prusa, shared).requests
        second = client(elegoo, shared).requests

        assert_equal [1], first.records.map(&.["id"].as_i)
        assert_equal [2], second.records.map(&.["id"].as_i)
        assert_equal 1, calls(prusa, Drar::Client::REQUESTS_PATH)
        assert_equal 1, calls(elegoo, Drar::Client::REQUESTS_PATH)
      end
    end
  end

  # --- Freshness -----------------------------------------------------------

  def test_a_max_age_response_is_reused_by_the_next_client
    Drar::Fake::Server.run do |server|
      server.path_headers[Drar::Client::REQUESTS_PATH] = cache_control("max-age=60")
      shared = cache

      first = client(server, shared).requests
      second = client(server, shared).requests

      assert_equal first.records.map(&.to_json), second.records.map(&.to_json)
      assert_equal 1, calls(server, Drar::Client::REQUESTS_PATH)
    end
  end

  def test_a_max_age_zero_response_is_not_reused_without_revalidation
    Drar::Fake::Server.run do |server|
      server.path_headers[Drar::Client::REQUESTS_PATH] = cache_control("max-age=0")
      shared = cache

      2.times { client(server, shared).requests }

      assert_equal 2, calls(server, Drar::Client::REQUESTS_PATH)
    end
  end

  def test_an_age_below_max_age_is_still_fresh
    Drar::Fake::Server.run do |server|
      server.path_headers[Drar::Client::REQUESTS_PATH] =
        headers(cache_control: "max-age=3600", age: "30")
      shared = cache

      2.times { client(server, shared).requests }

      assert_equal 1, calls(server, Drar::Client::REQUESTS_PATH)
    end
  end

  def test_an_age_at_max_age_is_stale
    Drar::Fake::Server.run do |server|
      server.path_headers[Drar::Client::REQUESTS_PATH] =
        headers(cache_control: "max-age=60", age: "60")
      shared = cache

      2.times { client(server, shared).requests }

      assert_equal 2, calls(server, Drar::Client::REQUESTS_PATH)
    end
  end

  def test_a_future_expires_header_is_a_hit
    Drar::Fake::Server.run do |server|
      server.path_headers[Drar::Client::REQUESTS_PATH] =
        headers(expires: HTTP.format_time(Time.utc + 1.hour))
      shared = cache

      2.times { client(server, shared).requests }

      assert_equal 1, calls(server, Drar::Client::REQUESTS_PATH)
    end
  end

  def test_a_past_expires_header_is_not_a_hit
    Drar::Fake::Server.run do |server|
      server.path_headers[Drar::Client::REQUESTS_PATH] =
        headers(expires: HTTP.format_time(Time.utc - 1.hour))
      shared = cache

      2.times { client(server, shared).requests }

      assert_equal 2, calls(server, Drar::Client::REQUESTS_PATH)
    end
  end

  def test_a_zero_ttl_disables_the_http_cache
    Drar::Fake::Server.run do |server|
      server.path_headers[Drar::Client::REQUESTS_PATH] = cache_control("max-age=60")
      shared = cache(0.seconds)

      2.times { client(server, shared).requests }

      assert_equal 2, calls(server, Drar::Client::REQUESTS_PATH)
    end
  end

  # --- Storage rules -------------------------------------------------------

  def test_a_no_store_response_is_never_reused
    Drar::Fake::Server.run do |server|
      server.path_headers[Drar::Client::REQUESTS_PATH] = cache_control("no-store")
      shared = cache

      2.times { client(server, shared).requests }

      assert_equal 2, calls(server, Drar::Client::REQUESTS_PATH)
    end
  end

  def test_a_no_store_response_drops_an_older_entry
    Drar::Fake::Server.run do |server|
      path = Drar::Client::REQUESTS_PATH
      server.path_headers[path] = cache_control("no-cache")
      server.etags[path] = %("v1")
      shared = cache

      client(server, shared).requests

      server.path_headers[path] = cache_control("no-store")
      server.etags[path] = %("v2")
      client(server, shared).requests
      assert_equal %("v1"), server.calls.last.headers["If-None-Match"]?

      server.path_headers[path] = cache_control("no-cache")
      server.etags[path] = %("v3")
      client(server, shared).requests

      assert_nil server.calls.last.headers["If-None-Match"]?
      assert_equal 3, calls(server, path)
    end
  end

  def test_a_no_cache_response_is_stored_but_revalidated
    Drar::Fake::Server.run do |server|
      path = Drar::Client::REQUESTS_PATH
      server.path_headers[path] = cache_control("no-cache")
      server.etags[path] = %("requests-v1")
      shared = cache

      first = client(server, shared).requests
      second = client(server, shared).requests

      assert_equal %("requests-v1"), server.calls.last.headers["If-None-Match"]?
      assert_equal first.records.map(&.to_json), second.records.map(&.to_json)
      assert_equal 2, calls(server, path)
    end
  end

  def test_a_vary_star_response_is_not_stored
    Drar::Fake::Server.run do |server|
      server.path_headers[Drar::Client::REQUESTS_PATH] =
        headers(cache_control: "max-age=60", vary: "*")
      shared = cache

      2.times { client(server, shared).requests }

      assert_equal 2, calls(server, Drar::Client::REQUESTS_PATH)
    end
  end

  def test_a_corrupt_cache_file_is_a_miss_and_the_api_still_answers
    Drar::Fake::Server.run do |server|
      server.path_headers[Drar::Client::REQUESTS_PATH] = cache_control("max-age=60")
      shared = cache

      client(server, shared).requests
      files = cache_files
      refute_empty files, "the response was not stored in the cache directory"
      files.each { |file| File.write(file, "not a cache entry") }

      page = client(server, shared).requests

      assert_equal 2, page.total_count
      assert_equal 2, calls(server, Drar::Client::REQUESTS_PATH)
    end
  end

  # --- Conditional requests -----------------------------------------------

  def test_a_stale_entry_is_revalidated_with_its_etag
    Drar::Fake::Server.run do |server|
      path = Drar::Client::REQUESTS_PATH
      server.path_headers[path] = cache_control("max-age=0")
      server.etags[path] = %("requests-v1")
      shared = cache

      first = client(server, shared).requests
      second = client(server, shared).requests

      assert_equal %("requests-v1"), server.calls.last.headers["If-None-Match"]?
      # The 304 carried no body, so this is the cached body.
      assert_equal first.records.map(&.to_json), second.records.map(&.to_json)
      assert_equal 2, calls(server, path)
    end
  end

  def test_a_non_304_answer_replaces_the_entry
    Drar::Fake::Server.run do |server|
      path = Drar::Client::REQUESTS_PATH
      server.path_headers[path] = cache_control("max-age=0")
      server.etags[path] = %("v1")
      shared = cache

      client(server, shared).requests

      server.request_records.clear
      server.request_records << JSON.parse(%({"id": 99, "product": {"name_uk": "Changed"}}))
      server.etags[path] = %("v2")
      replaced = client(server, shared).requests

      assert_equal [99], replaced.records.map(&.["id"].as_i)

      revalidated = client(server, shared).requests

      assert_equal %("v2"), server.calls.last.headers["If-None-Match"]?
      assert_equal [99], revalidated.records.map(&.["id"].as_i)
    end
  end

  # --- Mutations -----------------------------------------------------------

  def test_a_printer_status_change_invalidates_the_printer_list
    Drar::Fake::Server.run do |server|
      server.path_headers[Drar::Client::USER_PRINTERS_PATH] = cache_control("max-age=60")
      api = client(server, cache)

      api.printers
      api.printer_status(7, "maintenance")
      page = api.printers

      assert_equal 2, calls(server, Drar::Client::USER_PRINTERS_PATH, method: "GET")
      assert_equal "maintenance", page.records.find { |record| record["id"].as_i == 7 }.not_nil!["status"].as_s
    end
  end

  def test_creating_a_printer_invalidates_the_printer_list
    Drar::Fake::Server.run do |server|
      server.path_headers[Drar::Client::USER_PRINTERS_PATH] = cache_control("max-age=60")
      api = client(server, cache)

      before = api.printers
      api.create_printer({
        "name"                    => "New Printer",
        "x_size"                  => 1,
        "y_size"                  => 1,
        "z_size"                  => 1,
        "printer_type"            => "FDM",
        "printer_manufacturer_id" => 1,
      })
      after = api.printers

      assert_equal 2, calls(server, Drar::Client::USER_PRINTERS_PATH, method: "GET")
      assert_equal before.total_count + 1, after.total_count
    end
  end

  def test_deleting_a_printer_invalidates_the_printer_list
    Drar::Fake::Server.run do |server|
      server.path_headers[Drar::Client::USER_PRINTERS_PATH] = cache_control("max-age=60")
      api = client(server, cache)

      before = api.printers
      api.delete_printer(9)
      after = api.printers

      assert_equal 2, calls(server, Drar::Client::USER_PRINTERS_PATH, method: "GET")
      assert_equal before.total_count - 1, after.total_count
    end
  end

  def test_reading_a_notification_invalidates_its_cached_entry
    Drar::Fake::Server.run do |server|
      path = "#{Drar::Client::MY_USER_NOTIFICATIONS_PATH}/42"
      server.path_headers[path] = cache_control("max-age=60")
      api = client(server, cache)

      api.user_notification(42)
      api.read_user_notification(42)
      record = api.user_notification(42)

      assert_equal 2, calls(server, path, method: "GET")
      assert_equal "read", record["status"].as_s
    end
  end

  def test_creating_a_fulfillment_report_invalidates_related_request_and_report_cache
    Drar::Fake::Server.run do |server|
      server.path_headers["/api/fulfillment_requests/10"] = cache_control("max-age=60")
      server.path_headers["/api/fulfillment_reports"] = cache_control("max-age=60")
      api = client(server, cache)
      filters = {"fulfillment_request_id" => "10"}

      first_detail = api.fulfillment_request(10)
      first_list = api.fulfillment_reports(filters: filters)
      assert_equal first_detail.to_json, api.fulfillment_request(10).to_json
      assert_equal first_list.total_count, api.fulfillment_reports(filters: filters).total_count
      assert_equal 1, calls(server, "/api/fulfillment_requests/10", method: "GET")
      assert_equal 1, calls(server, "/api/fulfillment_reports", method: "GET")

      api.create_fulfillment_report({"fulfillment_request_id" => 10, "quantity_sent" => 5})

      after_list = api.fulfillment_reports(filters: filters)
      api.fulfillment_request(10)

      assert_equal 2, calls(server, "/api/fulfillment_requests/10", method: "GET")
      assert_equal 2, calls(server, "/api/fulfillment_reports", method: "GET")
      assert_equal first_list.total_count + 1, after_list.total_count
    end
  end

  def test_updating_a_fulfillment_report_invalidates_related_request_and_report_cache
    Drar::Fake::Server.run do |server|
      server.path_headers["/api/fulfillment_requests/10"] = cache_control("max-age=60")
      server.path_headers["/api/fulfillment_reports"] = cache_control("max-age=60")
      api = client(server, cache)
      filters = {"fulfillment_request_id" => "10"}

      api.fulfillment_request(10)
      api.fulfillment_reports(filters: filters)
      assert_equal 1, calls(server, "/api/fulfillment_requests/10", method: "GET")
      assert_equal 1, calls(server, "/api/fulfillment_reports", method: "GET")

      api.update_fulfillment_report(20, {"quantity_sent" => 7})

      after_list = api.fulfillment_reports(filters: filters)
      api.fulfillment_request(10)

      assert_equal 2, calls(server, "/api/fulfillment_requests/10", method: "GET")
      assert_equal 2, calls(server, "/api/fulfillment_reports", method: "GET")
      updated = after_list.records.find { |record| record["id"].as_i == 20 }.not_nil!
      assert_equal 7, updated["quantity_sent"].as_i
    end
  end

  def test_a_mutation_keeps_an_unrelated_cached_entry
    Drar::Fake::Server.run do |server|
      server.path_headers[Drar::Client::REQUESTS_PATH] = cache_control("max-age=60")
      server.path_headers[Drar::Client::USER_PRINTERS_PATH] = cache_control("max-age=60")
      api = client(server, cache)

      api.requests
      api.printers
      api.printer_status(7, "maintenance")
      api.requests
      api.printers

      assert_equal 1, calls(server, Drar::Client::REQUESTS_PATH)
      assert_equal 2, calls(server, Drar::Client::USER_PRINTERS_PATH, method: "GET")
    end
  end

  # --- Error responses ----------------------------------------------------

  def test_a_4xx_response_is_not_stored
    Drar::Fake::Server.run do |server|
      path = "#{Drar::Client::REQUESTS_PATH}/999"
      server.path_headers[path] = cache_control("max-age=60")
      api = client(server, cache)

      2.times do
        assert_raises(Drar::ClientError) { api.request(999) }
      end

      assert_equal 2, calls(server, path)
    end
  end

  def test_a_5xx_response_is_not_stored
    Drar::Fake::Server.run do |server|
      path = "#{Drar::Client::REQUESTS_PATH}/1"
      server.path_headers[path] = cache_control("max-age=60")
      server.path_failures[path] = {HTTP::Status::INTERNAL_SERVER_ERROR, %({"error":"boom"})}
      api = client(server, cache)

      2.times do
        assert_raises(Drar::ServerError) { api.request(1) }
      end

      assert_equal 2, calls(server, path)
    end
  end

  # --- Credential scoping ------------------------------------------------

  def test_two_credentials_do_not_share_a_cached_get
    Drar::Fake::Server.run do |server|
      path = Drar::Client::REQUESTS_PATH
      server.path_headers[path] = cache_control("max-age=60")
      shared = cache

      first = client(server, shared).requests
      assert_equal [1, 2], first.records.map(&.["id"].as_i)

      server.rotate_access_token!
      server.request_records.clear
      server.request_records << JSON.parse(%({"id": 99, "product": {"name_uk": "Other account"}}))
      second = client(server, shared).requests

      assert_equal [99], second.records.map(&.["id"].as_i)
      assert_equal 2, calls(server, path)
    end
  end

  # --- Vary --------------------------------------------------------------

  def test_a_vary_on_an_unaccounted_header_is_not_reused
    Drar::Fake::Server.run do |server|
      server.path_headers[Drar::Client::REQUESTS_PATH] =
        headers(cache_control: "max-age=60", vary: "Accept-Language")
      shared = cache

      2.times { client(server, shared).requests }

      assert_equal 2, calls(server, Drar::Client::REQUESTS_PATH)
    end
  end

  def test_a_vary_on_authorization_is_reused
    Drar::Fake::Server.run do |server|
      server.path_headers[Drar::Client::REQUESTS_PATH] =
        headers(cache_control: "max-age=60", vary: "Authorization")
      shared = cache

      2.times { client(server, shared).requests }

      assert_equal 1, calls(server, Drar::Client::REQUESTS_PATH)
    end
  end

  def test_a_vary_on_origin_is_reused
    Drar::Fake::Server.run do |server|
      server.path_headers["/api/requests"] =
        headers(cache_control: "max-age=60", vary: "origin")
      shared = cache

      first = client(server, shared).requests
      second = client(server, shared).requests

      assert_equal first.records.map(&.to_json), second.records.map(&.to_json)
      assert_equal [1, 2], second.records.map(&.["id"].as_i)
      assert_equal 1, calls(server, "/api/requests")
    end
  end

  # --- Revalidation headers ----------------------------------------------

  def test_a_304_with_no_store_drops_the_entry
    Drar::Fake::Server.run do |server|
      path = Drar::Client::REQUESTS_PATH
      server.path_headers[path] = cache_control("max-age=0")
      server.etags[path] = %("v1")
      api = client(server, cache)

      api.requests
      server.path_headers[path] = cache_control("no-store")
      api.requests

      assert_equal %("v1"), server.calls.last.headers["If-None-Match"]?

      api.requests

      assert_nil server.calls.last.headers["If-None-Match"]?
      assert_equal 3, calls(server, path)
    end
  end

  def test_a_304_with_max_age_makes_the_entry_fresh
    Drar::Fake::Server.run do |server|
      path = Drar::Client::REQUESTS_PATH
      server.path_headers[path] = cache_control("max-age=0")
      server.etags[path] = %("v1")
      api = client(server, cache)

      first = api.requests
      server.path_headers[path] = cache_control("max-age=60")
      second = api.requests

      assert_equal %("v1"), server.calls.last.headers["If-None-Match"]?
      assert_equal first.records.map(&.to_json), second.records.map(&.to_json)

      third = api.requests

      assert_equal second.records.map(&.to_json), third.records.map(&.to_json)
      assert_equal 2, calls(server, path)
    end
  end

  # --- Apparent age ------------------------------------------------------

  def test_an_old_date_makes_a_max_age_response_stale
    Drar::Fake::Server.run do |server|
      server.path_headers[Drar::Client::REQUESTS_PATH] =
        headers(cache_control: "max-age=60", date: HTTP.format_time(Time.utc - 2.minutes))
      shared = cache

      2.times { client(server, shared).requests }

      assert_equal 2, calls(server, Drar::Client::REQUESTS_PATH)
    end
  end

  def test_a_current_date_keeps_a_max_age_response_fresh
    Drar::Fake::Server.run do |server|
      server.path_headers[Drar::Client::REQUESTS_PATH] =
        headers(cache_control: "max-age=60", date: HTTP.format_time(Time.utc))
      shared = cache

      2.times { client(server, shared).requests }

      assert_equal 1, calls(server, Drar::Client::REQUESTS_PATH)
    end
  end

  # --- Invalidation under a base path ------------------------------------

  def test_a_mutation_invalidates_with_an_api_path_prefix
    Drar::Fake::Server.run do |server|
      server.path_prefix = "/v2"
      path = "/v2#{Drar::Client::USER_PRINTERS_PATH}"
      server.path_headers[path] = cache_control("max-age=60")
      shared = cache
      api = Drar::Client.new(
        "#{server.api_url}/v2",
        Drar::Session.new(access_token: server.access_token),
        cache: shared,
      )

      api.printers
      api.printer_status(7, "maintenance")
      page = api.printers

      assert_equal 2, calls(server, path, method: "GET")
      assert_equal "maintenance", page.records.find { |record| record["id"].as_i == 7 }.not_nil!["status"].as_s
    end
  end

  # --- Entries that must not shadow an older one -------------------------

  def test_a_stale_response_replaces_an_older_fresh_entry
    Drar::Fake::Server.run do |server|
      path = Drar::Client::PRINTER_MODELS_PATH
      server.path_headers[path] = cache_control("max-age=60")
      api = client(server, cache)

      first = api.printer_models
      assert_equal [10], first.records.map(&.["id"].as_i)

      server.path_headers.delete(path)
      server.printer_model_records.clear
      server.printer_model_records << JSON.parse(%({"id": 20, "name": "New"}))

      refreshed = api.printer_models(refresh: true)
      following = api.printer_models

      assert_equal [20], refreshed.records.map(&.["id"].as_i)
      assert_equal [20], following.records.map(&.["id"].as_i)
      assert_equal 3, calls(server, path)
    end
  end

  def test_an_invalid_max_age_is_stale
    Drar::Fake::Server.run do |server|
      server.path_headers[Drar::Client::PRINTER_MODELS_PATH] =
        cache_control("max-age=abc")
      api = client(server, cache)

      2.times { api.printer_model_catalog }

      assert_equal 2, calls(server, Drar::Client::PRINTER_MODELS_PATH)
    end
  end

  def test_an_invalid_expires_is_stale
    Drar::Fake::Server.run do |server|
      server.path_headers[Drar::Client::PRINTER_MODELS_PATH] =
        headers(expires: "0")
      api = client(server, cache)

      2.times { api.printer_model_catalog }

      assert_equal 2, calls(server, Drar::Client::PRINTER_MODELS_PATH)
    end
  end

  def test_a_no_cache_response_without_a_validator_is_not_kept
    Drar::Fake::Server.run do |server|
      server.path_headers[Drar::Client::REQUESTS_PATH] = cache_control("no-cache")
      shared = cache

      2.times { client(server, shared).requests }

      assert_equal 2, calls(server, Drar::Client::REQUESTS_PATH)
      assert_empty cache_files
    end
  end

  def test_a_304_merge_drops_the_stored_date_and_age
    Drar::Fake::Server.run do |server|
      path = Drar::Client::REQUESTS_PATH
      server.path_headers[path] = headers(
        cache_control: "max-age=0",
        date: HTTP.format_time(Time.utc - 1.hour),
        age: "3600",
      )
      server.etags[path] = %("v1")
      api = client(server, cache)

      api.requests

      server.path_headers[path] = cache_control("max-age=60")
      revalidated = api.requests

      assert_equal %("v1"), server.calls.last.headers["If-None-Match"]?
      assert_equal revalidated.records.map(&.to_json), api.requests.records.map(&.to_json)
      assert_equal 2, calls(server, path)
    end
  end
end
