require "http/client"
require "json"
require "time"

require "./cache"

module Drar
  # An HTTP response cache on top of `Cache`.
  #
  # Entries are keyed by the request (method, URL, query and credential
  # scope), stored with the response headers and body, and reused while fresh.
  # A stale entry with a validator is revalidated with a conditional request.
  class HTTPCache
    # One stored response.
    struct Entry
      getter status : Int32
      getter headers : HTTP::Headers
      getter body : String
      getter stored_at : Time
      getter expires_at : Time?
      getter etag : String?
      getter last_modified : String?

      def initialize(
        @status : Int32,
        @headers : HTTP::Headers,
        @body : String,
        @stored_at : Time,
        @expires_at : Time? = nil,
        @etag : String? = nil,
        @last_modified : String? = nil,
      )
      end

      # Whether the response may be reused at *now* without asking the API.
      def fresh?(now : Time = Time.utc) : Bool
        expires = @expires_at
        expires ? now < expires : false
      end

      # The header a conditional request sends, if the response has one.
      def validator : String?
        @etag || @last_modified
      end

      # The cached answer as the client would have read it.
      def to_response : HTTP::Client::Response
        HTTP::Client::Response.new(@status, @body, @headers)
      end

      def to_json_value : JSON::Any
        stored_headers = Hash(String, Array(String)).new
        @headers.each { |name, values| stored_headers[name] = values }

        JSON.parse({
          "status"        => @status,
          "headers"       => stored_headers,
          "body"          => @body,
          "stored_at"     => @stored_at.to_unix,
          "expires_at"    => @expires_at.try(&.to_unix),
          "etag"          => @etag,
          "last_modified" => @last_modified,
        }.to_json)
      end

      def self.from_json(value : JSON::Any) : self?
        hash = value.as_h?
        return unless hash

        status = hash["status"]?.try(&.as_i?)
        body = hash["body"]?.try(&.as_s?)
        stored_at = hash["stored_at"]?.try(&.as_i64?)
        return unless status && body && stored_at

        headers = HTTP::Headers.new
        hash["headers"]?.try(&.as_h?).try &.each do |name, stored|
          if values = stored.as_a?
            headers[name] = values.compact_map(&.as_s?)
          elsif text = stored.as_s?
            headers[name] = text
          end
        end

        expires_at = hash["expires_at"]?.try(&.as_i64?)
        new(
          status,
          headers,
          body,
          Time.unix(stored_at),
          expires_at.try { |unix| Time.unix(unix) },
          hash["etag"]?.try(&.as_s?),
          hash["last_modified"]?.try(&.as_s?),
        )
      end
    end

    def initialize(@cache : Cache)
    end

    # The stored answer for *key*, fresh or stale, or `nil`.
    def lookup(key : String) : Entry?
      @cache.get(key).try { |value| Entry.from_json(value) }
    end

    # Stores *response* under *key* when HTTP allows it, and says whether it
    # did. *default_ttl* is the lifetime for a response that carries no
    # freshness of its own, as reference data does.
    def store(
      key : String,
      response : HTTP::Client::Response,
      now : Time = Time.utc,
      default_ttl : Time::Span? = nil,
    ) : Bool
      return false unless response.status_code == 200

      headers = response.headers
      directives = cache_control(headers)
      if directives.has_key?("no-store") || vary_unsupported?(headers)
        @cache.delete(key)
        return false
      end

      expires = expires_at(headers, now, default_ttl)
      etag = headers["ETag"]?
      last_modified = headers["Last-Modified"]?
      # A response that is already stale and has no validator cannot be
      # reused, so it must not shadow an older entry either.
      if (expires.nil? || expires <= now) && etag.nil? && last_modified.nil?
        @cache.delete(key)
        return false
      end

      entry = Entry.new(response.status_code, headers, response.body, now, expires, etag, last_modified)
      @cache.set(key, entry.to_json_value, now, retention(expires, now))
      true
    end

    # Updates *entry* from a `304 Not Modified` answer and returns it.
    def revalidate(
      key : String,
      entry : Entry,
      response : HTTP::Client::Response,
      now : Time = Time.utc,
      default_ttl : Time::Span? = nil,
    ) : Entry
      headers = merged_headers(entry.headers, response.headers)
      if cache_control(headers).has_key?("no-store") || vary_unsupported?(headers)
        @cache.delete(key)
        return entry
      end

      expires = expires_at(headers, now, default_ttl) || now
      updated = Entry.new(
        entry.status,
        headers,
        entry.body,
        now,
        expires,
        headers["ETag"]? || entry.etag,
        headers["Last-Modified"]? || entry.last_modified,
      )
      @cache.set(key, updated.to_json_value, now, retention(expires, now))
      updated
    end

    # Removes every entry for a URL prefix, and returns the removed files.
    def invalidate(prefix : String) : Array(String)
      @cache.delete_matching(prefix)
    end

    # The directives of every Cache-Control header, lowercased.
    private def cache_control(headers : HTTP::Headers) : Hash(String, String)
      directives = Hash(String, String).new
      headers.get?("Cache-Control").try &.each do |header|
        header.split(',').each do |part|
          name, _, value = part.strip.partition('=')
          name = name.strip.downcase
          next if name.empty?

          directives[name] = value.strip.strip('"')
        end
      end
      directives
    end

    # Whether a Vary header names a request header this cache key does not
    # account for. The key carries the credential scope, and the client sends
    # no Origin header, so both Authorization and Origin are safe to reuse.
    private def vary_unsupported?(headers : HTTP::Headers) : Bool
      headers.get?("Vary").try do |values|
        values.any? do |value|
          value.split(',').any? do |name|
            !%w[authorization origin].includes?(name.strip.downcase)
          end
        end
      end || false
    end

    # When the response stops being fresh, or `nil` when it has no lifetime.
    private def expires_at(
      headers : HTTP::Headers,
      now : Time,
      default_ttl : Time::Span?,
    ) : Time?
      directives = cache_control(headers)
      if directives.has_key?("no-cache") || pragma_no_cache?(headers)
        return now
      end

      if value = directives["max-age"]?
        return max_age_expiry(headers, now, value)
      end

      if value = headers["Expires"]?
        return expires_expiry(now, value)
      end

      return now + default_ttl if default_ttl
      return now if headers["ETag"]? || headers["Last-Modified"]?

      nil
    end

    # The end of a `max-age` lifetime, corrected by Age and Date.
    private def max_age_expiry(headers : HTTP::Headers, now : Time, value : String) : Time
      seconds = value.to_i64?
      return now unless seconds

      age = headers["Age"]?.try(&.to_i64?) || 0_i64
      date = headers["Date"]?.try { |text| HTTP.parse_time(text) }
      apparent = date ? Math.max(0_i64, (now - date).total_seconds.to_i64) : 0_i64
      current = Math.max(age, apparent)
      now + Math.max(seconds - current, 0_i64).seconds
    end

    # The end of an `Expires` lifetime. An invalid date is already expired.
    private def expires_expiry(now : Time, value : String) : Time
      expires = HTTP.parse_time(value)
      return now unless expires

      remaining = (expires - now).total_seconds
      now + (remaining > 0 ? remaining.seconds : Time::Span.zero)
    end

    # `Pragma: no-cache` only counts when Cache-Control says nothing.
    private def pragma_no_cache?(headers : HTTP::Headers) : Bool
      return false if headers["Cache-Control"]?

      headers.get?("Pragma").try(&.any?(&.downcase.includes?("no-cache"))) || false
    end

    # How long the entry stays on disk. A cache with a zero lifetime is off.
    private def retention(expires : Time?, now : Time) : Time::Span
      return Time::Span.zero if @cache.ttl <= Time::Span.zero

      span = @cache.ttl
      if expires
        freshness = expires - now
        span = freshness if freshness > span
      end
      span
    end

    # The stored headers, with the 304's own headers over them. Age, Date and
    # the body headers are the 304's, never the old response's.
    private def merged_headers(stored : HTTP::Headers, fresh : HTTP::Headers) : HTTP::Headers
      merged = HTTP::Headers.new
      dropped = %w[age date content-length transfer-encoding connection]
      stored.each do |name, values|
        next if dropped.includes?(name.downcase)

        merged[name] = values
      end
      fresh.each do |name, values|
        next if %w[content-length transfer-encoding connection].includes?(name.downcase)

        merged[name] = values
      end
      merged
    end
  end
end
