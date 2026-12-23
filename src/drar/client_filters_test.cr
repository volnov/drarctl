require "file_utils"
require "minitest/autorun"
require "random/secure"
require "uri"

require "../drar"
require "./fake"

# :nodoc:
class ClientFiltersTest < Minitest::Test
  # The query parameters of the last call the fake server answered.
  private def params(server : Drar::Fake::Server) : Hash(String, String)
    URI::Params.parse(server.calls.last.query || "").to_h
  end

  def test_printer_models_reads_one_page_with_the_default_limit
    Drar::Fake::Server.run do |server|
      page = server.client.printer_models

      assert_equal 1, page.page
      assert_equal 1, page.total_count
      assert_equal 10, page.records.first["id"].as_i
      assert_equal Drar::Client::PRINTER_MODELS_PATH, server.calls.last.path
      assert_equal({"limit" => "30"}, params(server))
    end
  end

  # Replaces the fake server's models with *count* records shaped like the real
  # catalog response, with ids 1 through *count*.
  private def seed_models(server : Drar::Fake::Server, count : Int32) : Nil
    server.printer_model_records.clear
    count.times do |index|
      id = index + 1
      server.printer_model_records << JSON.parse({
        "id"                   => id,
        "name"                 => "Model #{id}",
        "x_size"               => 100,
        "y_size"               => 100,
        "z_size"               => 100,
        "printer_type"         => "FDM",
        "image_url"            => "https://example.test/model-#{id}.png",
        "filament_size"        => {"id" => 3, "size" => "1.75"},
        "printer_manufacturer" => {"id" => 1, "name" => "Prusa"},
      }.to_json)
    end
  end

  def test_printer_models_reads_a_real_shaped_catalog_page
    Drar::Fake::Server.run do |server|
      seed_models(server, 376)

      page = server.client.printer_models

      assert_equal 376, page.total_count
      assert_equal 13, page.total_pages
      assert_equal 30, page.records.size
      assert_equal "limit=30", server.calls.last.query
    end
  end

  def test_printer_models_sends_since_only_when_nonzero
    Drar::Fake::Server.run do |server|
      server.client.printer_models(since: 10_i64)

      assert_equal({"limit" => "30", "since" => "10"}, params(server))

      server.calls.clear
      server.client.printer_models(since: 0_i64)

      assert_equal({"limit" => "30"}, params(server))
    end
  end

  def test_printer_models_sends_the_page_size
    Drar::Fake::Server.run do |server|
      server.client.printer_models(limit: 2)

      assert_equal "2", params(server)["limit"]?
    end
  end

  def test_printer_models_sends_every_filter
    Drar::Fake::Server.run do |server|
      server.client.printer_models(
        filters: {"manufacturer" => "1", "q" => "MK4", "sort" => "-name"},
      )

      sent = params(server)
      assert_equal "30", sent["limit"]?
      assert_equal "1", sent["manufacturer"]?
      assert_equal "MK4", sent["q"]?
      assert_equal "-name", sent["sort"]?
    end
  end

  def test_printer_models_type_filter_uses_numeric_ids
    Drar::Fake::Server.run do |server|
      server.printer_model_records.clear
      server.printer_model_records << JSON.parse(%({"id": 1, "name": "Filament", "printer_type": "fdm"}))
      server.printer_model_records << JSON.parse(%({"id": 2, "name": "Resin", "printer_type": "sla"}))

      sla = server.client.printer_models(filters: {"type" => "1"})

      assert_equal 1, sla.total_count
      assert_equal [2], sla.records.map(&.["id"].as_i)

      server.calls.clear
      both = server.client.printer_models(filters: {"type" => "0,1"})

      assert_equal 2, both.total_count
      assert_equal [1, 2], both.records.map(&.["id"].as_i)
    end
  end

  def test_requests_sends_filters_after_the_page
    Drar::Fake::Server.run do |server|
      server.client.requests(page: 1, per_page: 5, filters: {"type" => "print"})

      assert_equal "page=1&per_page=5&type=print", server.calls.last.query
    end
  end

  def test_fulfillment_requests_sends_filters_after_the_page
    Drar::Fake::Server.run do |server|
      server.client.fulfillment_requests(
        page: 2,
        per_page: 3,
        filters: {"archived" => "true", "request_type" => "soldering"},
      )

      assert_equal "page=2&per_page=3&archived=true&request_type=soldering", server.calls.last.query
    end
  end

  def test_fulfillment_reports_sends_filters_after_the_page
    Drar::Fake::Server.run do |server|
      server.client.fulfillment_reports(
        page: 1,
        per_page: 5,
        filters: {"day_start" => "2025-05-01"},
      )

      assert_equal "page=1&per_page=5&day_start=2025-05-01", server.calls.last.query
    end
  end

  def test_filters_are_empty_by_default
    Drar::Fake::Server.run do |server|
      server.client.requests(page: 2, per_page: 3)

      assert_equal "page=2&per_page=3", server.calls.last.query
    end
  end

  def test_requests_filters_cannot_override_the_page
    Drar::Fake::Server.run do |server|
      server.client.requests(
        page: 2,
        per_page: 3,
        filters: {"page" => "9", "per_page" => "8", "type" => "print"},
      )

      assert_equal "page=2&per_page=3&type=print", server.calls.last.query
    end
  end

  def test_fulfillment_reports_filters_cannot_override_the_page
    Drar::Fake::Server.run do |server|
      server.client.fulfillment_reports(
        page: 3,
        per_page: 4,
        filters: {"page" => "9", "per_page" => "8", "sort" => "created_at"},
      )

      assert_equal "page=3&per_page=4&sort=created_at", server.calls.last.query
    end
  end

  def test_a_printer_type_filter_is_not_served_from_an_unfiltered_cached_response
    directory = File.join(Dir.tempdir, "drarctl-client-filters-test-#{Process.pid}-#{Random::Secure.hex(8)}")

    begin
      Drar::Fake::Server.run do |server|
        cache_control = HTTP::Headers.new
        cache_control["Cache-Control"] = "max-age=60"
        server.path_headers[Drar::Client::USER_PRINTERS_PATH] = cache_control
        client = Drar::Client.new(
          server.api_url,
          Drar::Session.new(access_token: server.access_token),
          cache: Drar::Cache.new(directory, Drar::Cache::DEFAULT_TTL),
        )

        all = client.printers
        again = client.printers

        assert_equal all.records.map(&.to_json), again.records.map(&.to_json)
        assert_equal 1, server.calls.count { |call| call.path == "/api/user_printers" }

        filtered = client.printers(filters: {"printer_type" => "SLA"})

        assert_equal 2, all.total_count
        assert_equal 1, filtered.total_count
        assert_equal [9], filtered.records.map(&.["id"].as_i)
        assert_equal 2, server.calls.count { |call| call.path == "/api/user_printers" }

        cached = client.printers(filters: {"printer_type" => "SLA"})

        assert_equal filtered.records.map(&.to_json), cached.records.map(&.to_json)
        assert_equal 2, server.calls.count { |call| call.path == "/api/user_printers" }
      end
    ensure
      FileUtils.rm_rf(directory)
    end
  end
end
