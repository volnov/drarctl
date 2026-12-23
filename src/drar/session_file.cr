require "base64"
require "json"
require "log"
require "openssl"
require "random/secure"

require "c/unistd"

require "./error"

module Drar
  # The file a session is kept in between runs.
  #
  # It sits under the XDG state directory, in a folder only its owner can
  # enter, and holds the tokens as JSON. It is encrypted with AES-256-GCM under
  # a local key, or under a key derived from a passphrase with PBKDF2.
  #
  # The key comes from `DRAR_SESSION_KEY` or `DRAR_SESSION_KEY_FILE`, or is
  # created beside the config. The passphrase is read from `DRAR_PASSPHRASE`,
  # or asked for on a terminal.
  class SessionFile
    # The file could not be read, decrypted or written.
    class Error < Drar::Error
    end

    # Points somewhere other than the default path.
    ENV_PATH = "DRAR_SESSION_FILE"

    # The passphrase that encrypts the file, when one is wanted.
    ENV_PASSPHRASE = "DRAR_PASSPHRASE"

    # A base64-encoded 32-byte key that encrypts the file.
    ENV_KEY = "DRAR_SESSION_KEY"

    # A file holding a base64-encoded 32-byte key.
    ENV_KEY_FILE = "DRAR_SESSION_KEY_FILE"

    # The cipher the envelope names, and the two ways to derive its key.
    CIPHER  = "aes-256-gcm"
    KDF     = "pbkdf2-hmac-sha256"
    KEY_KDF = "raw-key"

    # How hard PBKDF2 works, how long the salt, IV and key are, and the range a
    # stored file may claim so a hostile one cannot make the KDF expensive.
    ITERATIONS     =   210_000
    MIN_ITERATIONS =     1_000
    MAX_ITERATIONS = 1_000_000
    SALT_SIZE      =        16
    IV_SIZE        =        12
    KEY_SIZE       =        32

    # The version of the envelope an encrypted file starts with.
    VERSION = 1

    # The folder and key file a default session is kept under.
    APP_DIRECTORY = "drarctl"
    KEY_FILE_NAME = "session.key"

    getter path : String

    # The passphrase that encrypts the file, or `nil` for plain JSON.
    getter passphrase : String?

    # The key that encrypts the file, or `nil`.
    getter key_path : String?

    # The old temporary file this one is read from until it is written again.
    getter legacy_path : String?

    @source_path : String?

    def initialize(
      @path : String,
      @passphrase : String? = nil,
      @input : IO? = nil,
      @error : IO? = nil,
      *,
      @key : Bytes? = nil,
      @key_text : String? = nil,
      @key_path : String? = nil,
      @legacy_path : String? = nil,
      @read_legacy : Bool = true,
    )
    end

    # The file `DRAR_SESSION_FILE` names, or the default one.
    def self.from_env(
      env : Hash(String, String) = ENV.to_h,
      input : IO? = nil,
      error : IO? = nil,
    ) : SessionFile
      explicit = env[ENV_PATH]?.presence
      passphrase = env[ENV_PASSPHRASE]?.presence
      key_text = env[ENV_KEY]?.presence
      key_path = env[ENV_KEY_FILE]?.presence
      # The default file is encrypted for free; an explicit path stays under the
      # caller's control until it asks for a passphrase or a key.
      if passphrase.nil? && key_text.nil? && key_path.nil? && explicit.nil?
        key_path = default_key_path(env)
      end

      new(
        explicit || default_path(env),
        passphrase,
        input,
        error,
        key_text: key_text,
        key_path: key_path,
        legacy_path: legacy_path(env),
        read_legacy: explicit.nil?,
      )
    end

    # `$XDG_STATE_HOME/drarctl/session.json`, then
    # `$HOME/.local/state/drarctl/session.json`, then a folder under the
    # temporary directory.
    def self.default_path(env : Hash(String, String) = ENV.to_h) : String
      File.join(state_directory(env), "session.json")
    end

    # The directory the default session is kept in.
    def self.state_directory(env : Hash(String, String) = ENV.to_h) : String
      if base = xdg_directory(env, "XDG_STATE_HOME")
        File.join(base, APP_DIRECTORY)
      elsif home = env["HOME"]?.presence
        File.join(home, ".local", "state", APP_DIRECTORY)
      else
        File.join(temp_directory(env), "#{APP_DIRECTORY}-#{LibC.getuid}")
      end
    end

    # The key file for the default session: `$XDG_CONFIG_HOME/drarctl/session.key`,
    # then `$HOME/.config/drarctl/session.key`, then the temporary fallback.
    def self.default_key_path(env : Hash(String, String) = ENV.to_h) : String
      File.join(config_directory(env), KEY_FILE_NAME)
    end

    # The directory the default key is kept in.
    def self.config_directory(env : Hash(String, String) = ENV.to_h) : String
      if base = xdg_directory(env, "XDG_CONFIG_HOME")
        File.join(base, APP_DIRECTORY)
      elsif home = env["HOME"]?.presence
        File.join(home, ".config", APP_DIRECTORY)
      else
        File.join(temp_directory(env), "#{APP_DIRECTORY}-#{LibC.getuid}")
      end
    end

    # The old session under the temporary directory, read until the next write
    # moves it to the XDG path.
    def self.legacy_path(env : Hash(String, String) = ENV.to_h) : String
      File.join(temp_directory(env), "#{APP_DIRECTORY}-#{LibC.getuid}", "session.json")
    end

    private def self.temp_directory(env : Hash(String, String)) : String
      env["TMPDIR"]?.presence || Dir.tempdir
    end

    # An XDG base directory is honored only when it is absolute, as the spec
    # says; a relative one would make the session depend on the current folder.
    private def self.xdg_directory(env : Hash(String, String), name : String) : String?
      value = env[name]?.presence
      return unless value && Path[value].absolute?

      value
    end

    # A 32-byte key from its base64 text.
    def self.decode_key(text : String, source : String) : Bytes
      key = Base64.decode(text.strip)
      unless key.size == KEY_SIZE
        raise Error.new("the session key #{source} is not readable: expected #{KEY_SIZE} base64-encoded bytes")
      end

      key
    rescue Base64::Error
      raise Error.new("the session key #{source} is not readable: expected #{KEY_SIZE} base64-encoded bytes")
    end

    # What the file holds, or `nil` when there is no file.
    def read : JSON::Any?
      text = contents
      return unless text

      json = parse(text)
      json = JSON.parse(decrypt(json)) if encrypted?(json)

      # A session is an object of named fields; anything else is a file this
      # program did not write.
      return json if json.as_h?

      raise Error.new("the session file #{source} is not readable: the root is not an object")
    rescue ex : JSON::ParseException | Base64::Error | ArgumentError
      raise Error.new("the session file #{source} is not readable: #{ex.message}")
    end

    # Stores *payload*, the JSON text of a session, encrypted when there is a
    # passphrase or a key.
    def write(payload : String) : Nil
      ensure_directory(File.dirname(@path))
      atomic_write(@path, seal(payload) || payload)
      @source_path = @path
      remove_legacy
    end

    # Removes the file, and the old one it was read from, when they are there.
    def delete : Nil
      paths = [@path, @legacy_path].compact
      paths.uniq!
      paths.each do |path|
        File.delete(path)
      rescue File::NotFoundError
        nil
      rescue ex : File::Error
        raise Error.new("the session file #{path} cannot be removed: #{ex.message}")
      end
      @source_path = nil
    end

    # Whether the file on disk is an encrypted envelope.
    #
    # A file this build cannot parse is not one: the command that reads it
    # reports the problem, and `auth login` is free to replace it.
    def encrypted? : Bool
      text = contents
      return false unless text

      encrypted?(parse(text))
    rescue Error | JSON::ParseException
      false
    end

    # Asks for the passphrase to encrypt with, when the environment has none,
    # no key is configured, and there is a terminal to type on. An empty answer
    # keeps it plain.
    def ask_passphrase : Nil
      return if @passphrase || @key || @key_text || @key_path

      answer = ask("Passphrase to encrypt the session file (empty for none): ")
      return unless answer

      again = ask("Again: ")
      unless answer == again
        raise Error.new("the passphrases do not match: run 'drarctl auth login' again")
      end

      @passphrase = answer
    end

    # Refuses to replace an encrypted file with a plain one just because no
    # passphrase or key was offered: signing in again must not quietly drop
    # encryption.
    def refuse_downgrade : Nil
      return if @passphrase || !encrypted?
      return if encryption_key(create: true)

      raise Error.new(
        "the session file #{source} is encrypted: set #{ENV_PASSPHRASE}, #{ENV_KEY} or #{ENV_KEY_FILE} to sign in again",
      )
    end

    # The new file, or the old temporary one until the next write moves it.
    private def contents : String?
      if text = contents_at(@path)
        @source_path = @path
        return text
      end

      legacy = @legacy_path
      return if !@read_legacy || legacy.nil? || legacy == @path

      text = contents_at(legacy)
      @source_path = legacy unless text.nil?
      text
    end

    # The file the last read came from, for stamps and error messages.
    def source : String
      @source_path || @path
    end

    private def contents_at(path : String) : String?
      info = File.info?(path, follow_symlinks: false)
      return unless info

      # A token file is read only when it is a regular file of ours: a symlink
      # or another user's file in a shared temporary directory is not one.
      unless info.file? && info.owner_id == LibC.getuid.to_s
        raise Error.new("the session file #{path} is not yours: remove it")
      end

      # The file holds bearer tokens. A mode wider than 0600 is somebody else's
      # change; tighten it rather than keep reading it, and carry on.
      unless (info.permissions.value & 0o077) == 0
        begin
          File.chmod(path, 0o600)
        rescue ex : File::Error
          Log.debug { "the session file could not be tightened to 0600: #{ex.message}" }
        end
      end

      File.read(path)
    rescue ex : File::Error
      raise Error.new("the session file #{path} cannot be read: #{ex.message}")
    end

    private def parse(text : String) : JSON::Any
      JSON.parse(text)
    end

    private def encrypted?(json : JSON::Any) : Bool
      !json.as_h?.try(&.["drarctl_session"]?).nil?
    end

    # The JSON envelope around *payload*, or `nil` when there is neither a
    # passphrase nor a key.
    private def seal(payload : String) : String?
      if passphrase = @passphrase
        salt = Random::Secure.random_bytes(SALT_SIZE)
        iv = Random::Secure.random_bytes(IV_SIZE)
        cipher = cipher(:encrypt, passphrase, salt, iv)
        sealed = seal_with(cipher, payload)

        envelope(sealed, cipher.gcm_tag, iv, salt: salt)
      elsif key = encryption_key(create: true)
        iv = Random::Secure.random_bytes(IV_SIZE)
        cipher = cipher(:encrypt, key, iv)
        sealed = seal_with(cipher, payload)

        envelope(sealed, cipher.gcm_tag, iv)
      end
    end

    private def seal_with(cipher : OpenSSL::Cipher, payload : String) : Bytes
      sealed = IO::Memory.new
      sealed.write(cipher.update(payload))
      sealed.write(cipher.final)
      sealed.to_slice
    end

    private def envelope(data : Bytes, tag : Bytes, iv : Bytes, salt : Bytes? = nil) : String
      JSON.build do |json|
        json.object do
          json.field "drarctl_session", VERSION
          json.field "cipher", CIPHER
          if salt
            json.field "kdf", KDF
            json.field "iterations", ITERATIONS
            json.field "salt", Base64.strict_encode(salt)
          else
            json.field "kdf", KEY_KDF
          end
          json.field "iv", Base64.strict_encode(iv)
          json.field "tag", Base64.strict_encode(tag)
          json.field "data", Base64.strict_encode(data)
        end
      end
    end

    private def decrypt(envelope : JSON::Any) : String
      kdf = verify_envelope(envelope)
      key_mode = kdf == KEY_KDF
      unlocked : String? = nil

      if key_mode
        key = encryption_key(create: false)
        unless key
          raise Error.new(
            "the session file #{source} is encrypted: the key #{@key_path || ENV_KEY} is missing",
          )
        end

        iv = decode(envelope, "iv")
        cipher = cipher(:decrypt, key, iv)
      else
        passphrase = @passphrase || ask("Session passphrase: ")
        unless passphrase
          raise Error.new(
            "the session file #{source} is encrypted: set #{ENV_PASSPHRASE}, or run it on a terminal",
          )
        end

        salt = decode(envelope, "salt")
        iv = decode(envelope, "iv")
        cipher = cipher(:decrypt, passphrase, salt, iv, iterations(envelope))
        unlocked = passphrase
      end

      cipher.gcm_tag = decode(envelope, "tag")

      opened = IO::Memory.new
      opened.write(cipher.update(decode(envelope, "data")))
      opened.write(cipher.final)
      text = opened.to_s

      # Keep only a passphrase that actually unlocked the file: a later write
      # must seal it again with it, and a typo must not poison the shell.
      @passphrase = unlocked if unlocked
      text
    rescue OpenSSL::Cipher::Error
      if key_mode
        raise Error.new("the session file #{source} could not be decrypted: the session key is wrong")
      end

      raise Error.new("the session file #{source} could not be decrypted: the passphrase is wrong")
    end

    # Refuses an envelope this build cannot open, instead of reporting a wrong
    # passphrase for it. Returns the envelope's key derivation.
    private def verify_envelope(envelope : JSON::Any) : String
      # `Int64`, so an envelope carrying a number bigger than an `Int32` is a
      # mismatch rather than an overflow.
      version = envelope["drarctl_session"]?.try(&.as_i64?)
      cipher = envelope["cipher"]?.try(&.as_s?)

      if kdf = envelope["kdf"]?.try(&.as_s?)
        if version == VERSION.to_i64 && cipher == CIPHER && (kdf == KDF || kdf == KEY_KDF)
          return kdf
        end
      end

      raise Error.new("the session file #{source} was written by another drarctl: remove it and sign in again")
    end

    # How hard the envelope says its key was derived, kept inside a range a
    # corrupt or hostile file cannot push into a CPU burn.
    private def iterations(envelope : JSON::Any) : Int32
      stated = envelope["iterations"]?.try(&.as_i64?) || ITERATIONS.to_i64

      stated.clamp(MIN_ITERATIONS.to_i64, MAX_ITERATIONS.to_i64).to_i32
    end

    private def cipher(
      mode : Symbol,
      passphrase : String,
      salt : Bytes,
      iv : Bytes,
      iterations : Int32 = ITERATIONS,
    ) : OpenSSL::Cipher
      cipher = OpenSSL::Cipher.new(CIPHER)
      mode == :encrypt ? cipher.encrypt : cipher.decrypt
      cipher.key = key(passphrase, salt, iterations)
      cipher.iv = iv
      cipher
    end

    private def cipher(mode : Symbol, key : Bytes, iv : Bytes) : OpenSSL::Cipher
      cipher = OpenSSL::Cipher.new(CIPHER)
      mode == :encrypt ? cipher.encrypt : cipher.decrypt
      cipher.key = key
      cipher.iv = iv
      cipher
    end

    private def key(passphrase : String, salt : Bytes, iterations : Int32 = ITERATIONS) : Bytes
      OpenSSL::PKCS5.pbkdf2_hmac(passphrase, salt, iterations, OpenSSL::Algorithm::SHA256, KEY_SIZE)
    end

    # The key for this file: given, read from the key file, or created when
    # *create* is set. `nil` means the caller writes plain JSON.
    private def encryption_key(create : Bool) : Bytes?
      if text = @key_text
        @key = SessionFile.decode_key(text, ENV_KEY)
        @key_text = nil
      end
      if key = @key
        return key
      end
      path = @key_path
      return unless path

      if key = load_key(path)
        @key = key
        return key
      end

      return unless create

      begin
        key = create_key(path)
        @key = key
        key
      rescue ex : Error
        message = "the session key #{path} could not be created: #{ex.message}"
        if io = @error
          io.puts "warning: #{message}; the session is stored unencrypted"
          io.flush
        else
          Log.warn { message }
        end
        nil
      end
    end

    # The key in *path*, or `nil` when the file is not there.
    private def load_key(path : String) : Bytes?
      info = File.info?(path, follow_symlinks: false)
      return unless info

      unless info.file? && info.owner_id == LibC.getuid.to_s
        raise Error.new("the session key #{path} is not yours: remove it")
      end
      unless (info.permissions.value & 0o077) == 0
        begin
          File.chmod(path, 0o600)
        rescue ex : File::Error
          Log.debug { "the session key could not be tightened to 0600: #{ex.message}" }
        end
      end

      SessionFile.decode_key(File.read(path), path)
    rescue ex : File::Error
      raise Error.new("the session key #{path} cannot be read: #{ex.message}")
    end

    private def create_key(path : String) : Bytes
      ensure_directory(File.dirname(path))
      key = Random::Secure.random_bytes(KEY_SIZE)
      atomic_write(path, Base64.strict_encode(key))
      key
    end

    private def decode(envelope : JSON::Any, name : String) : Bytes
      text = envelope[name]?.try(&.as_s?)
      raise ArgumentError.new("the envelope has no #{name}") unless text

      Base64.decode(text)
    end

    private def atomic_write(path : String, text : String) : Nil
      temporary = "#{path}.#{Process.pid}.#{Random::Secure.hex(4)}.tmp"

      begin
        File.open(temporary, "w", 0o600) do |handle|
          handle.print(text)
          handle.flush
          handle.fsync
        end
        File.chmod(temporary, 0o600)
        File.rename(temporary, path)
      rescue ex : File::Error
        File.delete?(temporary)
        raise Error.new("the file #{path} cannot be written: #{ex.message}")
      end
    end

    private def ensure_directory(directory : String) : Nil
      info = File.info?(directory, follow_symlinks: false)
      return verify_directory(directory, info) if info

      # Missing parents are ordinary user directories; only the session folder
      # itself is private.
      Dir.mkdir_p(directory)
      File.chmod(directory, 0o700)
    rescue ex : File::Error
      raise Error.new("the directory #{directory} cannot be created: #{ex.message}")
    end

    # A directory that was already there is used as it is: it may be `$HOME` or
    # a checkout, and a token file is not a reason to chmod somebody's tree.
    # Only the file inside is forced to 0600.
    private def verify_directory(directory : String, info : File::Info?) : Nil
      return if info.try(&.type.directory?) && info.try(&.owner_id) == LibC.getuid.to_s

      raise Error.new("the directory #{directory} is not a directory of yours: remove it or choose another")
    end

    # The old temporary session goes once the new one is safely written.
    private def remove_legacy : Nil
      legacy = @legacy_path
      return if !@read_legacy || legacy.nil? || legacy == @path

      File.delete?(legacy)
    rescue ex : File::Error
      Log.debug { "the old session file could not be removed: #{ex.message}" }
    end

    # One answer from the terminal, with the echo turned off when it can be.
    private def ask(prompt : String) : String?
      input = @input
      error = @error
      return unless input && error && terminal?(input)

      error.print prompt
      error.flush
      answer = hidden(input)
      error.puts
      answer.try(&.strip).presence
    end

    private def hidden(input : IO) : String?
      silence(input)
      begin
        input.gets
      ensure
        unsilence(input)
      end
    end

    private def silence(input : IO) : Nil
      Process.run("stty", ["-echo"], input: input, output: Process::Redirect::Close, error: Process::Redirect::Close)
    rescue Exception
      nil
    end

    private def unsilence(input : IO) : Nil
      Process.run("stty", ["echo"], input: input, output: Process::Redirect::Close, error: Process::Redirect::Close)
    rescue Exception
      nil
    end

    private def terminal?(input : IO) : Bool
      input.is_a?(IO::FileDescriptor) && input.tty?
    end
  end
end
