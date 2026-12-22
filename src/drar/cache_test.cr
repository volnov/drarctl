require "file_utils"
require "json"
require "minitest/autorun"
require "random/secure"

require "./cache"

# :nodoc:
class CacheTest < Minitest::Test
  @directory : String = ""
  @cache : Drar::Cache = Drar::Cache.new("")

  def setup
    @directory = File.join(Dir.tempdir, "drarctl-cache-test-#{Process.pid}-#{Random::Secure.hex(8)}")
    @cache = Drar::Cache.new(@directory)
  end

  def teardown
    FileUtils.rm_rf(@directory)
  end

  private def value(id : Int32 = 1) : JSON::Any
    JSON.parse(%({"id": #{id}, "name": "Prusa"}))
  end

  def test_set_then_get_returns_the_value
    @cache.set("manufacturers", value)

    assert_equal value, @cache.get("manufacturers")
  end

  def test_a_missing_key_is_nil
    assert_nil @cache.get("never-written")
  end

  def test_set_replaces_an_existing_entry
    @cache.set("models", value(1))
    @cache.set("models", value(2))

    assert_equal 2, @cache.get("models").not_nil!["id"].as_i
  end

  def test_an_entry_expires_after_the_ttl
    cache = Drar::Cache.new(@directory, 1.hour)
    written = Time.utc - 2.hours
    cache.set("models", value, now: written)

    assert_nil cache.get("models")
    assert_equal value, cache.get("models", now: written + 30.minutes)
  end

  def test_fetch_returns_a_cached_value_without_calling_the_block
    @cache.set("models", value(1))
    calls = 0

    result = @cache.fetch("models") do
      calls += 1
      value(2)
    end

    assert_equal 0, calls
    assert_equal 1, result["id"].as_i
  end

  def test_fetch_calls_the_block_and_stores_its_value_on_a_miss
    calls = 0

    result = @cache.fetch("models") do
      calls += 1
      value
    end

    assert_equal 1, calls
    assert_equal value, result
    assert_equal value, @cache.get("models")
  end

  def test_fetch_refresh_calls_the_block_and_replaces_the_entry
    @cache.set("models", value(1))

    result = @cache.fetch("models", refresh: true) { value(2) }

    assert_equal 2, result["id"].as_i
    assert_equal 2, @cache.get("models").not_nil!["id"].as_i
  end

  def test_a_corrupt_cache_file_is_a_miss
    path = @cache.path("broken")
    Dir.mkdir_p(File.dirname(path))
    File.write(path, "not json")

    assert_nil @cache.get("broken")
  end

  def test_keys_with_separators_round_trip
    key = "models:printer/1 some name"
    @cache.set(key, value)

    assert_equal value, @cache.get(key)
  end

  def test_a_key_stays_directly_inside_the_directory
    ["models", "printer:1", "some key", "a/b/c", "../escape", "..", "a b:c/d"].each do |key|
      path = @cache.path(key)

      assert_equal @directory, File.dirname(path), key
      assert path.starts_with?("#{@directory}/"), key
      assert File.expand_path(path).starts_with?("#{File.expand_path(@directory)}/"), key
    end
  end

  def test_delete_removes_one_entry
    @cache.set("one", value(1))
    @cache.set("two", value(2))

    @cache.delete("one")

    assert_nil @cache.get("one")
    assert_equal value(2), @cache.get("two")
  end

  def test_delete_of_a_missing_entry_is_fine
    @cache.delete("never-written")
  end

  def test_clear_removes_every_entry
    @cache.set("one", value(1))
    @cache.set("two", value(2))

    @cache.clear

    assert_nil @cache.get("one")
    assert_nil @cache.get("two")
  end

  def test_from_env_reads_the_directory_and_the_ttl
    cache = Drar::Cache.from_env({
      "DRAR_CACHE_DIR" => "/var/tmp/drarctl-cache",
      "DRAR_CACHE_TTL" => "60",
    })

    assert_equal "/var/tmp/drarctl-cache", cache.directory
    assert_equal 60.seconds, cache.ttl
  end

  def test_from_env_defaults_the_ttl
    cache = Drar::Cache.from_env({"DRAR_CACHE_DIR" => "/var/tmp/drarctl-cache"})

    assert_equal Drar::Cache::DEFAULT_TTL, cache.ttl
  end

  def test_from_env_treats_a_zero_ttl_as_expiring_immediately
    cache = Drar::Cache.from_env({
      "DRAR_CACHE_DIR" => @directory,
      "DRAR_CACHE_TTL" => "0",
    })
    cache.set("models", value, now: Time.utc - 1.minute)

    assert_nil cache.get("models")
  end

  def test_from_env_falls_back_to_the_default_ttl_for_invalid_values
    ["", "abc", "-1", "1.5"].each do |ttl|
      cache = Drar::Cache.from_env({"DRAR_CACHE_TTL" => ttl})

      assert_equal Drar::Cache::DEFAULT_TTL, cache.ttl, ttl
    end
  end

  def test_default_directory_prefers_xdg_cache_home
    directory = Drar::Cache.default_directory({"XDG_CACHE_HOME" => "/custom/cache"})

    assert_equal "/custom/cache/drarctl", directory
  end

  def test_default_directory_falls_back_to_home
    directory = Drar::Cache.default_directory({
      "XDG_CACHE_HOME" => "",
      "HOME"           => "/home/maker",
    })

    assert_equal "/home/maker/.cache/drarctl", directory
  end

  def test_default_directory_without_xdg_or_home_is_under_the_temp_directory
    directory = Drar::Cache.default_directory({} of String => String)

    assert directory.starts_with?(Dir.tempdir), directory
    assert directory.includes?("drarctl"), directory
  end

  def test_a_zero_ttl_disables_the_cache
    cache = Drar::Cache.new(@directory, 0.seconds)
    cache.set("models", value)

    refute File.exists?(cache.path("models"))
    assert_nil cache.get("models")
  end

  def test_an_extreme_ttl_is_clamped
    cache = Drar::Cache.from_env({
      "DRAR_CACHE_DIR" => @directory,
      "DRAR_CACHE_TTL" => "1000000000000",
    })

    assert_equal Drar::Cache::MAX_TTL, cache.ttl
    cache.set("models", value)
    assert_equal value, cache.get("models")
  end

  def test_an_entry_with_another_version_is_a_miss
    path = @cache.path("old")
    Dir.mkdir_p(File.dirname(path))
    File.write(path, %({"version": 999, "key": "old", "expires_at": #{(Time.utc + 1.hour).to_unix}, "value": {"id": 1}}))

    assert_nil @cache.get("old")
  end

  def test_an_entry_under_another_key_is_a_miss
    path = @cache.path("one")
    Dir.mkdir_p(File.dirname(path))
    File.write(path, %({"version": #{Drar::Cache::VERSION}, "key": "two", "expires_at": #{(Time.utc + 1.hour).to_unix}, "value": {"id": 1}}))

    assert_nil @cache.get("one")
  end

  def test_a_raising_block_stores_nothing
    assert_raises { @cache.fetch("models") { raise "boom" } }

    assert_nil @cache.get("models")
  end

  def test_the_entry_file_and_the_directory_are_private
    @cache.set("models", value)

    entry = File.info(@cache.path("models")).not_nil!.permissions.value & 0o777
    directory = File.info(@directory).not_nil!.permissions.value & 0o777

    assert_equal 0o600, entry
    assert_equal 0o700, directory
  end

  def test_a_symlinked_cache_directory_keeps_its_target_permissions
    target = File.join(Dir.tempdir, "drarctl-cache-target-#{Process.pid}-#{Random::Secure.hex(8)}")
    link = File.join(Dir.tempdir, "drarctl-cache-link-#{Process.pid}-#{Random::Secure.hex(8)}")
    Dir.mkdir_p(target)
    File.chmod(target, 0o755)
    File.symlink(target, link)

    begin
      Drar::Cache.new(link).set("models", value)

      assert_equal 0o755, File.info(target).not_nil!.permissions.value & 0o777
    ensure
      File.delete?(link)
      FileUtils.rm_rf(target)
    end
  end

  def test_clear_removes_leftover_temporary_files
    temporary = "#{@cache.path("models")}.123.tmp"
    Dir.mkdir_p(File.dirname(temporary))
    File.write(temporary, "partial")

    @cache.clear

    refute File.exists?(temporary)
  end
end
