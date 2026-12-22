require "file_utils"
require "http/client"
require "minitest/autorun"

require "../../cli"
require "../test_helper"

# :nodoc:
class CLICommandsHttpCacheTraceTest < Minitest::Test
  include Drar::CLI::TestHelper

  # Runs the block with a fake server whose cache directory is removed after.
  private def with_cache_server(&)
    with_server do |server|
      yield server
    ensure
      FileUtils.rm_rf(cache_dir(server))
    end
  end

  private def cache_control(value : String) : HTTP::Headers
    headers = HTTP::Headers.new
    headers["Cache-Control"] = value
    headers
  end

  private def cache_lines(error : String) : Array(String)
    error.lines.select(&.includes?("Cache "))
  end

  # The cache file a trace line names.
  private def cache_file(line : String) : String
    match = line.match(/file=(\S+)/)
    assert match, "the cache line names no file: #{line}"
    match.not_nil![1]
  end

  # Asserts a cache line names an absolute file under the run's cache
  # directory, and returns it.
  private def assert_names_cache_file(line : String, server : Drar::Fake::Server) : String
    file = cache_file(line)

    assert_equal file, File.expand_path(file)
    assert file.starts_with?("#{cache_dir(server)}/"), file
    file
  end

  def test_verbose_traces_a_miss_then_a_hit
    with_cache_server do |server|
      path = Drar::Client::REQUESTS_PATH
      server.path_headers[path] = cache_control("max-age=60")

      code, _output, error = run_cli(["requests", "list", "--verbose"], api_env(server))

      assert_equal 0, code
      miss = cache_lines(error).find(&.includes?("Cache miss"))
      refute_nil miss, "the first lookup was not traced as a miss"
      assert_names_cache_file(miss.not_nil!, server)

      code, _output, error = run_cli(["requests", "list", "--verbose"], api_env(server))

      assert_equal 0, code
      hit = cache_lines(error).find(&.includes?("Cache hit"))
      refute_nil hit, "the second lookup was not traced as a hit"
      file = assert_names_cache_file(hit.not_nil!, server)
      assert File.exists?(file)
      assert_equal 1, server.calls.count { |call| call.path == path }
    end
  end

  def test_verbose_traces_a_revalidation
    with_cache_server do |server|
      path = Drar::Client::REQUESTS_PATH
      server.path_headers[path] = cache_control("max-age=0")
      server.etags[path] = %("requests-v1")

      run_cli(["requests", "list", "--verbose"], api_env(server))
      code, output, error = run_cli(["requests", "list", "--verbose"], api_env(server))

      assert_equal 0, code
      assert_includes output, "Tourniquet"
      line = cache_lines(error).find(&.includes?("Cache revalidate"))
      refute_nil line, "the conditional lookup was not traced as a revalidation"
      assert_names_cache_file(line.not_nil!, server)
      assert_equal 2, server.calls.count { |call| call.path == path }
    end
  end

  def test_verbose_traces_a_mutation_invalidation
    with_cache_server do |server|
      server.path_headers[Drar::Client::USER_PRINTERS_PATH] = cache_control("max-age=60")

      run_cli(["printers", "list", "--verbose"], api_env(server))
      code, _output, error = run_cli(
        ["printers", "update", "7", "--status=working", "--verbose"],
        api_env(server),
      )

      assert_equal 0, code
      line = cache_lines(error).find(&.includes?("Cache invalidate"))
      refute_nil line, "the mutation did not trace an invalidation"
      assert_match(/removed=[1-9]\d*/, line.not_nil!)
      assert_names_cache_file(line.not_nil!, server)

      code, _output, error = run_cli(["printers", "list", "--verbose"], api_env(server))

      assert_equal 0, code
      refute error.lines.any? { |entry| entry.includes?("Cache hit") && entry.includes?(Drar::Client::USER_PRINTERS_PATH) }
      assert_equal 2, server.calls.count { |call| call.method == "GET" && call.path == Drar::Client::USER_PRINTERS_PATH }
    end
  end

  def test_without_verbose_the_http_cache_is_not_traced
    with_cache_server do |server|
      server.path_headers[Drar::Client::REQUESTS_PATH] = cache_control("max-age=60")

      2.times do
        code, _output, error = run_cli(["requests", "list"], api_env(server))

        assert_equal 0, code
        assert_empty cache_lines(error)
      end
    end
  end
end
