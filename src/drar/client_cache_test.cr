require "file_utils"
require "json"
require "minitest/autorun"
require "random/secure"

require "./cache"
require "./client"
require "./fake"
require "./session"

# :nodoc:
class ClientCacheTest < Minitest::Test
  @directory : String = ""

  def setup
    @directory = File.join(Dir.tempdir, "drarctl-client-cache-test-#{Process.pid}-#{Random::Secure.hex(8)}")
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

  private def calls(server : Drar::Fake::Server, path : String) : Int32
    server.calls.count { |call| call.path == path }
  end

  private def seed_models(server : Drar::Fake::Server, count : Int32) : Nil
    server.printer_model_records.clear
    count.times do |index|
      id = index + 1
      server.printer_model_records << JSON.parse({
        "id"           => id,
        "name"         => "Model #{id}",
        "printer_type" => "FDM",
      }.to_json)
    end
  end

  def test_printer_manufacturers_are_cached_for_the_next_client
    Drar::Fake::Server.run do |server|
      shared = cache

      first = client(server, shared).printer_manufacturers
      second = client(server, shared).printer_manufacturers

      assert_equal ["Prusa", "Elegoo"], first.map(&.["name"].as_s)
      assert_equal first.map(&.to_json), second.map(&.to_json)
      assert_equal 1, calls(server, "/api/printers/manufacturers")
    end
  end

  def test_refresh_reads_the_manufacturers_again
    Drar::Fake::Server.run do |server|
      api = client(server, cache)
      api.printer_manufacturers
      server.printer_manufacturer_records.clear
      server.printer_manufacturer_records << JSON.parse(%({"id": 3, "name": "Bambu"}))

      refreshed = api.printer_manufacturers(refresh: true)
      cached = api.printer_manufacturers

      assert_equal ["Bambu"], refreshed.map(&.["name"].as_s)
      assert_equal ["Bambu"], cached.map(&.["name"].as_s)
      assert_equal 2, calls(server, "/api/printers/manufacturers")
    end
  end

  def test_printer_model_catalog_reads_every_page_and_caches_it
    Drar::Fake::Server.run do |server|
      seed_models(server, 150)
      api = client(server, cache)

      catalog = api.printer_model_catalog

      assert_equal 150, catalog.size
      assert_equal 1, catalog.first["id"].as_i
      assert_equal 150, catalog.last["id"].as_i
      model_calls = server.calls.select { |call| call.path == "/api/printers/models" }
      assert_equal ["limit=100", "limit=100&since=100"], model_calls.map(&.query.to_s)

      again = api.printer_model_catalog

      assert_equal 150, again.size
      assert_equal 2, calls(server, "/api/printers/models")
    end
  end

  def test_printer_models_pages_are_not_cached
    Drar::Fake::Server.run do |server|
      api = client(server, cache)

      2.times { api.printer_models }

      assert_equal 2, calls(server, "/api/printers/models")
    end
  end

  def test_without_a_cache_every_call_reads_the_api
    Drar::Fake::Server.run do |server|
      api = client(server)

      2.times { api.printer_manufacturers }
      2.times { api.printer_model_catalog }

      assert_equal 2, calls(server, "/api/printers/manufacturers")
      assert_equal 2, calls(server, "/api/printers/models")
    end
  end

  def test_cache_entries_are_scoped_to_the_api_url
    Drar::Fake::Server.run do |prusa|
      Drar::Fake::Server.run do |elegoo|
        prusa.printer_manufacturer_records.clear
        prusa.printer_manufacturer_records << JSON.parse(%({"id": 1, "name": "Prusa"}))
        elegoo.printer_manufacturer_records.clear
        elegoo.printer_manufacturer_records << JSON.parse(%({"id": 2, "name": "Elegoo"}))
        shared = cache

        first = client(prusa, shared).printer_manufacturers
        second = client(elegoo, shared).printer_manufacturers

        assert_equal ["Prusa"], first.map(&.["name"].as_s)
        assert_equal ["Elegoo"], second.map(&.["name"].as_s)
        assert_equal 1, calls(prusa, "/api/printers/manufacturers")
        assert_equal 1, calls(elegoo, "/api/printers/manufacturers")
      end
    end
  end

  def test_an_expired_entry_is_read_again
    Drar::Fake::Server.run do |server|
      api = client(server, cache(0.seconds))

      2.times { api.printer_manufacturers }

      assert_equal 2, calls(server, "/api/printers/manufacturers")
    end
  end

  def test_an_empty_manufacturers_response_is_not_cached
    Drar::Fake::Server.run do |server|
      server.printer_manufacturer_records.clear
      api = client(server, cache)

      first = api.printer_manufacturers
      second = api.printer_manufacturers

      assert_empty first
      assert_empty second
      assert_equal 2, calls(server, "/api/printers/manufacturers")
    end
  end

  def test_an_empty_model_catalog_is_not_cached
    Drar::Fake::Server.run do |server|
      seed_models(server, 0)
      api = client(server, cache)

      first = api.printer_model_catalog
      second = api.printer_model_catalog

      assert_empty first
      assert_empty second
      assert_equal 2, calls(server, "/api/printers/models")
    end
  end

  def test_the_api_url_is_normalized_for_the_cache_key
    Drar::Fake::Server.run do |server|
      shared = cache

      first = client(server, shared).printer_manufacturers
      second = Drar::Client.new(
        "#{server.api_url}/",
        Drar::Session.new(access_token: server.access_token),
        cache: shared,
      ).printer_manufacturers

      assert_equal first.map(&.to_json), second.map(&.to_json)
      assert_equal 1, calls(server, "/api/printers/manufacturers")
    end
  end
end
