require "file_utils"
require "minitest/autorun"

require "../../cli"
require "../test_helper"

# :nodoc:
class CLICommandsCatalogCacheTest < Minitest::Test
  include Drar::CLI::TestHelper

  # Runs the block with a fake server whose cache directory is removed after.
  private def with_cache_server(&)
    with_server do |server|
      yield server
    ensure
      FileUtils.rm_rf(cache_dir(server))
    end
  end

  private def calls(server : Drar::Fake::Server, path : String) : Int32
    server.calls.count { |call| call.path == path }
  end

  # The cache file a trace line names.
  private def traced_file(line : String) : String
    line.match(/file=(\S+)/).not_nil![1]
  end

  def test_printer_models_list_reuses_the_manufacturers_cache
    with_cache_server do |server|
      2.times do
        code, _output, error = run_cli(["printer-models", "list", "--manufacturer=Prusa"], api_env(server))

        assert_equal 0, code
        assert_empty error
      end

      assert_equal 1, calls(server, "/api/printers/manufacturers")
    end
  end

  def test_printers_create_reuses_the_model_catalog_cache
    with_cache_server do |server|
      2.times do
        code, _output, error = run_cli(["printers", "create", "--model=MK4"], api_env(server))

        assert_equal 0, code
        assert_empty error
      end

      model_reads = server.calls.count { |call| call.method == "GET" && call.path == "/api/printers/models" }
      assert_equal 1, model_reads
    end
  end

  def test_a_zero_ttl_reads_the_manufacturers_on_every_run
    with_cache_server do |server|
      env = api_env(server).merge({"DRAR_CACHE_TTL" => "0"})

      2.times do
        code, _output, error = run_cli(["printer-models", "list", "--manufacturer=Prusa"], env)

        assert_equal 0, code
        assert_empty error
      end

      assert_equal 2, calls(server, "/api/printers/manufacturers")
    end
  end

  def test_a_zero_ttl_reads_the_model_catalog_on_every_run
    with_cache_server do |server|
      env = api_env(server).merge({"DRAR_CACHE_TTL" => "0"})

      2.times do
        code, _output, error = run_cli(["printers", "create", "--model=MK4"], env)

        assert_equal 0, code
        assert_empty error
      end

      model_reads = server.calls.count { |call| call.method == "GET" && call.path == "/api/printers/models" }
      assert_equal 2, model_reads
    end
  end

  def test_verbose_printer_manufacturers_list_traces_only_the_cache_hit
    with_cache_server do |server|
      code, _output, error = run_cli(["printer-manufacturers", "list", "--verbose"], api_env(server))

      assert_equal 0, code
      refute error.lines.any?(&.includes?("Cache "))

      code, _output, error = run_cli(["printer-manufacturers", "list", "--verbose"], api_env(server))

      assert_equal 0, code
      hit = error.lines.find(&.includes?("Cache hit key=manufacturers "))
      refute_nil hit
      refute_includes hit.not_nil!, "Cache miss"
      refute_includes hit.not_nil!, "(fetching from the API)"
      refute error.lines.any?(&.includes?("Cache miss"))

      file = traced_file(hit.not_nil!)
      assert_equal file, File.expand_path(file)
      assert file.starts_with?("#{cache_dir(server)}/")
      assert File.exists?(file)
    end
  end

  def test_verbose_printer_models_catalog_traces_only_the_cache_hit
    with_cache_server do |server|
      code, _output, error = run_cli(["printers", "create", "--model=MK4", "--verbose"], api_env(server))

      assert_equal 0, code
      refute error.lines.any?(&.includes?("Cache "))

      code, _output, error = run_cli(["printers", "create", "--model=MK4", "--verbose"], api_env(server))

      assert_equal 0, code
      hit = error.lines.find(&.includes?("Cache hit key=printer_models "))
      refute_nil hit
      refute_includes hit.not_nil!, "Cache miss"
      refute_includes hit.not_nil!, "(fetching from the API)"
      refute error.lines.any?(&.includes?("Cache miss"))

      file = traced_file(hit.not_nil!)
      assert_equal file, File.expand_path(file)
      assert file.starts_with?("#{cache_dir(server)}/")
      assert File.exists?(file)
    end
  end

  def test_without_verbose_the_cache_is_not_traced
    with_cache_server do |server|
      2.times do
        code, _output, error = run_cli(["printer-manufacturers", "list"], api_env(server))

        assert_equal 0, code
        refute error.lines.any?(&.includes?("Cache "))
      end
    end
  end
end
