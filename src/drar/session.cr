require "log"

require "./error"
require "./session_file"

module Drar
  # The tokens of one `drarctl` process.
  #
  # It may be hung on a `SessionFile`: the first token read then loads the file,
  # and every change writes it back, so a sign-in outlives the run. A session
  # without a file lives in memory only, which is what tests build.
  #
  # `DRAR_ACCESS_TOKEN` seeds a session for scripted runs. It beats the file and
  # is never written to it: an environment token stays in the environment.
  class Session
    # How long before the recorded expiry an access token is treated as
    # expired, so a request does not race the clock.
    SKEW = 30.seconds

    # The environment variable a scripted run can seed the session with.
    ENV_ACCESS_TOKEN = "DRAR_ACCESS_TOKEN"

    # Where the session is kept between runs, or `nil` for one that lives in
    # memory only.
    getter file : SessionFile?

    def initialize(
      @access_token : String? = nil,
      @refresh_token : String? = nil,
      @expires_at : Time? = nil,
      @client_id : String? = nil,
      @file : SessionFile? = nil,
    )
      # A session given a file reads it on first use; one without a file has
      # nothing to read. An explicit token wins over the file. Set in the body:
      # a parameter default would be evaluated before `@file` is assigned.
      @loaded = @file.nil? || !@access_token.try(&.presence).nil?
    end

    # Builds a session seeded with `DRAR_ACCESS_TOKEN`, when it holds
    # something.
    def self.from_env(env : Hash(String, String) = ENV.to_h) : Session
      new(access_token: env[ENV_ACCESS_TOKEN]?.presence)
    end

    # The session for one run: `DRAR_ACCESS_TOKEN` when it is set, the stored
    # file otherwise. The file is read on first use, so a command that never
    # needs a token — `version`, `help` — never opens it. `auth login` only
    # peeks at it, to refuse replacing an encrypted file with a plain one.
    def self.open(
      env : Hash(String, String) = ENV.to_h,
      input : IO? = nil,
      error : IO? = nil,
    ) : Session
      session = from_env(env)
      session.attach(SessionFile.from_env(env, input, error), read: session.access_token.nil?)
      session
    end

    # Hangs this session on *file*, to read on first use when *read* is set.
    def attach(file : SessionFile, read : Bool = true) : Nil
      @file = file
      @loaded = !read
    end

    # Stores a token response. *expires_in* is in seconds.
    def store(
      access_token : String?,
      refresh_token : String? = nil,
      expires_in : Int32? = nil,
      client_id : String? = nil,
    ) : Nil
      load_file
      @access_token = access_token.presence
      @refresh_token = refresh_token.presence || @refresh_token
      @expires_at = expires_in ? Time.utc + expires_in.seconds : nil
      @client_id = client_id.presence || @client_id
      save_file
    end

    # The access token, or `nil` when nothing signed in.
    def access_token : String?
      load_file
      @access_token
    end

    # The refresh token, or `nil` when the session has none.
    def refresh_token : String?
      load_file
      @refresh_token
    end

    # When the access token expires, or `nil` when that is unknown.
    def expires_at : Time?
      load_file
      @expires_at
    end

    # The client the tokens were granted to, kept so a refresh can name it.
    def client_id : String?
      load_file
      @client_id
    end

    # The access token, or raises when nothing signed in.
    def access_token! : String
      access_token || raise MissingCredentialError.new("not signed in: run 'drarctl auth login'")
    end

    # The refresh token, or raises when the session has none.
    def refresh_token! : String
      refresh_token || raise MissingCredentialError.new("the session cannot be refreshed: run 'drarctl auth login'")
    end

    def refreshable? : Bool
      !refresh_token.nil?
    end

    # Whether the access token is expired, or close enough to it.
    def expired? : Bool
      expires = expires_at
      return false unless expires

      Time.utc >= expires - SKEW
    end

    # Forgets every token, and removes the file they were kept in.
    #
    # A file that cannot be removed is an error here: the caller asked for the
    # tokens to be gone from disk, and saying so is better than letting a spent
    # refresh token survive. `forget` is the tolerant variant, for logout.
    def clear : Nil
      @loaded = true
      @access_token = nil
      @refresh_token = nil
      @expires_at = nil
      @client_id = nil
      @file.try &.delete
    end

    # Forgets every token, and tries to remove the file.
    #
    # Returns whether the file is gone. Logout uses this: it already did what
    # the user asked by forgetting the tokens, so a file that cannot be removed
    # is a warning, not a failure.
    def forget : Bool
      clear
      true
    rescue ex : Drar::Error
      Log.debug { "the session file could not be removed: #{ex.message}" }
      false
    end

    @access_token : String?
    @refresh_token : String?
    @expires_at : Time?

    # Reads the file the first time a token is wanted, and only then: a signed
    # out run should not need a passphrase.
    #
    # Nothing is marked loaded until every field has been read and converted, so
    # a failed read reports the same problem every time instead of quietly
    # looking signed out.
    private def load_file : Nil
      return if @loaded

      file = @file
      unless file
        @loaded = true
        return
      end

      json = file.read
      unless json
        @loaded = true
        return
      end

      access_token = text(file, json, "access_token")
      refresh_token = text(file, json, "refresh_token")
      expires_at = time(file, json, "expires_at")
      client_id = text(file, json, "client_id")

      @access_token = access_token
      @refresh_token = refresh_token
      @expires_at = expires_at
      @client_id = client_id
      @loaded = true
    end

    # One string field, or a complaint when the file holds something else. A
    # blank string is no token at all.
    private def text(file : SessionFile, json : JSON::Any, name : String) : String?
      value = json[name]?
      return if value.nil? || value.raw.nil?

      string = value.as_s? || raise SessionFile::Error.new(
        "the session file #{file.path} is not readable: #{name} is not a string",
      )

      string.presence
    end

    private def save_file : Nil
      file = @file
      return unless file

      file.write(JSON.build do |json|
        json.object do
          json.field "access_token", @access_token
          json.field "refresh_token", @refresh_token
          json.field "expires_at", @expires_at.try(&.to_utc.to_rfc3339)
          json.field "client_id", @client_id
        end
      end)
    end

    # `expires_at` as the API would have written it: RFC 3339, or epoch seconds
    # for a file written by an older build.
    private def time(file : SessionFile, json : JSON::Any, name : String) : Time?
      value = json[name]?
      return if value.nil? || value.raw.nil?

      converted = case raw = value.raw
                  when String then parse_time(raw)
                  when Int64  then epoch(raw)
                  end

      converted || unreadable(file, name)
    end

    private def parse_time(text : String) : Time?
      Time.parse_rfc3339(text)
    rescue Time::Format::Error
      nil
    end

    # A timestamp that only just fits a `Time`, so a hostile number cannot
    # overflow to an unhandled exception.
    private def epoch(seconds : Int64) : Time?
      return unless 0 <= seconds < 253_402_300_800

      Time.unix(seconds)
    end

    private def unreadable(file : SessionFile, name : String) : NoReturn
      raise SessionFile::Error.new(
        "the session file #{file.path} is not readable: #{name} is not a timestamp",
      )
    end
  end
end
