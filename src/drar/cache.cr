require "c/unistd"
require "digest/sha256"
require "json"
require "log"
require "random/secure"
require "time"

module Drar
  # A small on-disk cache for reference data, one JSON file per key.
  #
  # Entries expire after *ttl*. A missing, unreadable, corrupt or expired file
  # is a miss, never an error: the cache only saves a request.
  class Cache
    # Points the cache somewhere other than the XDG cache directory.
    ENV_DIR = "DRAR_CACHE_DIR"

    # Sets the entry lifetime, in seconds. `0` disables the cache.
    ENV_TTL = "DRAR_CACHE_TTL"

    # How long an entry is kept unless the environment says otherwise.
    DEFAULT_TTL = 24.hours

    # The longest lifetime an entry can be given, so a huge value cannot
    # overflow the expiry arithmetic.
    MAX_TTL = 365.days

    # The entry format this build writes. An older or newer one is a miss.
    VERSION = 1

    # The prefix of every file the cache owns, so `#clear` leaves others alone.
    FILE_PREFIX = "cache-"

    getter directory : String
    getter ttl : Time::Span

    def initialize(@directory : String, ttl : Time::Span = DEFAULT_TTL)
      @ttl = ttl.clamp(Time::Span.zero, MAX_TTL)
    end

    # The cache the environment names, or the default one.
    def self.from_env(env : Hash(String, String) = ENV.to_h) : Cache
      directory = env[ENV_DIR]?.presence || default_directory(env)
      new(directory, ttl(env))
    end

    private def self.ttl(env : Hash(String, String)) : Time::Span
      seconds = env[ENV_TTL]?.try(&.to_i64?)
      return DEFAULT_TTL unless seconds && seconds >= 0

      Math.min(seconds, MAX_TTL.total_seconds.to_i64).seconds
    end

    # `$XDG_CACHE_HOME/drarctl`, then `$HOME/.cache/drarctl`, then a folder
    # under the temporary directory.
    def self.default_directory(env : Hash(String, String) = ENV.to_h) : String
      if base = env["XDG_CACHE_HOME"]?.presence
        File.join(base, "drarctl")
      elsif home = env["HOME"]?.presence
        File.join(home, ".cache", "drarctl")
      else
        File.join(Dir.tempdir, "drarctl-#{LibC.getuid}")
      end
    end

    # The file *key* is kept in. The name is a digest, so any key stays a
    # single file directly inside the directory.
    def path(key : String) : String
      File.join(@directory, "#{FILE_PREFIX}#{Digest::SHA256.hexdigest(key)}.json")
    end

    # The value stored under *key*, or `nil` when there is none, it expired, or
    # the file cannot be trusted. A zero TTL disables the cache.
    def get(key : String, now : Time = Time.utc) : JSON::Any?
      return if @ttl <= Time::Span.zero

      entry = read_entry(path(key), now, key)
      entry.try { |value| value["value"]? }
    end

    # Stores *value* under *key* until it expires. A zero TTL disables the
    # cache, so nothing is written.
    def set(key : String, value : JSON::Any, now : Time = Time.utc) : Nil
      set(key, value, now, @ttl)
    end

    # Stores *value* under *key* for *ttl*, so one entry can outlive or
    # underlive the cache's own lifetime.
    def set(key : String, value : JSON::Any, now : Time, ttl : Time::Span) : Nil
      return if @ttl <= Time::Span.zero

      ttl = ttl.clamp(Time::Span.zero, MAX_TTL)
      return if ttl <= Time::Span.zero

      ensure_directory
      atomic_write(path(key), {
        "version"    => VERSION,
        "key"        => key,
        "expires_at" => (now + ttl).to_unix,
        "value"      => value,
      }.to_json)
    rescue ex : File::Error
      # A cache that cannot be written is only a lost shortcut.
      Log.debug { "the cache entry #{key} could not be written: #{ex.message}" }
    end

    # The value under *key*, computing and storing it when it is missing (or
    # always, with *refresh*).
    def fetch(key : String, refresh : Bool = false, & : -> JSON::Any) : JSON::Any
      unless refresh
        if value = get(key)
          return value
        end
      end

      value = yield
      set(key, value)
      value
    end

    # Removes one entry, when it is there.
    def delete(key : String) : Nil
      File.delete(path(key))
    rescue File::NotFoundError
      nil
    rescue File::Error
      nil
    end

    # Removes every entry whose key starts with *prefix*, and returns the files
    # it removed. Entries are matched by their stored key, since a file name is
    # only a digest.
    def delete_matching(prefix : String) : Array(String)
      removed = [] of String
      Dir.glob(File.join(@directory, "#{FILE_PREFIX}*.json")).each do |file|
        entry = read_entry(file)
        key = entry.try(&.["key"]?.try(&.as_s?))
        next unless key.try(&.starts_with?(prefix))

        File.delete(file)
        removed << file
      rescue File::Error
        nil
      end
      removed
    end

    # Removes every entry this cache wrote, including leftover temporary files.
    def clear : Nil
      Dir.glob(File.join(@directory, "#{FILE_PREFIX}*.json*")).each do |file|
        File.delete(file)
      rescue File::Error
        nil
      end
    end

    # One stored entry, or `nil` when its file is missing, unreadable, corrupt,
    # foreign, of another version, for another key, or expired at *now*.
    private def read_entry(file : String, now : Time? = nil, key : String? = nil) : JSON::Any?
      info = File.info?(file, follow_symlinks: false)
      # Only a regular file of ours is read: a symlink or another user's file
      # in a shared directory is not an entry this cache wrote.
      return unless info.try(&.file?) && info.try(&.owner_id) == LibC.getuid.to_s

      entry = JSON.parse(File.read(file))
      return unless entry["version"]?.try(&.as_i?) == VERSION
      return unless key.nil? || entry["key"]?.try(&.as_s?) == key

      if now
        expires_at = entry["expires_at"]?.try(&.as_i64?)
        return unless expires_at
        return if now.to_unix >= expires_at
      end

      entry
    rescue File::NotFoundError
      nil
    rescue File::Error | JSON::ParseException
      nil
    end

    private def ensure_directory : Nil
      info = File.info?(@directory, follow_symlinks: false)
      # An existing entry, a symlink included, is used as it is: chmod would
      # follow the link and change a directory this cache does not own.
      return if info

      Dir.mkdir_p(@directory)
      File.chmod(@directory, 0o700)
    end

    private def atomic_write(file : String, text : String) : Nil
      temporary = "#{file}.#{Process.pid}.#{Random::Secure.hex(4)}.tmp"

      begin
        File.open(temporary, "w", 0o600) do |handle|
          handle.print(text)
          handle.flush
          handle.fsync
        end
        File.rename(temporary, file)
      rescue ex : File::Error
        File.delete?(temporary)
        raise ex
      end
    end
  end
end
