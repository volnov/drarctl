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
      @loaded : Bool = true,
    )
    end

    # Builds a session seeded with `DRAR_ACCESS_TOKEN`, when it holds
    # something.
    def self.from_env(env : Hash(String, String) = ENV.to_h) : Session
      new(access_token: env[ENV_ACCESS_TOKEN]?.presence)
    end

    # The session for one run: `DRAR_ACCESS_TOKEN` when it is set, the stored
    # file otherwise. The file is read on first use, so a command that never
    # touches a token — `version`, `help`, `auth login` — never opens it.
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
    def clear : Nil
      # Do not read the file only to empty it again.
      @loaded = true
      @access_token = nil
      @refresh_token = nil
      @expires_at = nil
      @client_id = nil
      @file.try &.delete
    end

    @access_token : String?
    @refresh_token : String?
    @expires_at : Time?

    # Reads the file the first time a token is wanted, and only then: a signed
    # out run should not need a passphrase.
    private def load_file : Nil
      return if @loaded

      @loaded = true
      file = @file
      return unless file

      json = file.read
      return unless json

      @access_token = json["access_token"]?.try(&.as_s?).presence
      @refresh_token = json["refresh_token"]?.try(&.as_s?).presence
      @expires_at = time(json["expires_at"]?)
      @client_id = json["client_id"]?.try(&.as_s?).presence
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

    private def time(value : JSON::Any?) : Time?
      case raw = value.try(&.raw)
      when String then parse_time(raw)
      when Int64  then Time.unix(raw)
      end
    end

    private def parse_time(text : String) : Time?
      Time.parse_rfc3339(text)
    rescue Time::Format::Error
      nil
    end
  end
end
