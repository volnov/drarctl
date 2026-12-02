require "base64"
require "json"
require "openssl"
require "random/secure"

require "c/unistd"

require "./error"

module Drar
  # The file a session is kept in between runs.
  #
  # It sits under the system temporary directory, in a folder only its owner can
  # enter, and holds the tokens as JSON. With a passphrase it is encrypted with
  # AES-256-GCM instead, the key coming from PBKDF2 over that passphrase.
  #
  # The passphrase is read from `DRAR_PASSPHRASE`, or asked for on a terminal.
  class SessionFile
    # The file could not be read, decrypted or written.
    class Error < Drar::Error
    end

    # Points somewhere other than the default path.
    ENV_PATH = "DRAR_SESSION_FILE"

    # The passphrase that encrypts the file, when one is wanted.
    ENV_PASSPHRASE = "DRAR_PASSPHRASE"

    # The cipher the envelope names, and the key derivation behind it.
    CIPHER = "aes-256-gcm"
    KDF    = "pbkdf2-hmac-sha256"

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

    getter path : String

    # The passphrase that encrypts the file, or `nil` for plain JSON.
    getter passphrase : String?

    def initialize(
      @path : String,
      @passphrase : String? = nil,
      @input : IO? = nil,
      @error : IO? = nil,
    )
    end

    # The file `DRAR_SESSION_FILE` names, or the default one.
    def self.from_env(
      env : Hash(String, String) = ENV.to_h,
      input : IO? = nil,
      error : IO? = nil,
    ) : SessionFile
      new(env[ENV_PATH]?.presence || default_path, env[ENV_PASSPHRASE]?.presence, input, error)
    end

    # `drarctl-<uid>/session.json` under the temporary directory.
    def self.default_path : String
      File.join(Dir.tempdir, "drarctl-#{LibC.getuid}", "session.json")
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

      raise Error.new("the session file #{@path} is not readable: the root is not an object")
    rescue ex : JSON::ParseException | Base64::Error | ArgumentError
      raise Error.new("the session file #{@path} is not readable: #{ex.message}")
    end

    # Stores *payload*, the JSON text of a session, encrypted when there is a
    # passphrase.
    def write(payload : String) : Nil
      ensure_directory
      atomic_write(seal(payload) || payload)
    end

    # Removes the file, when it is there.
    def delete : Nil
      File.delete(@path)
    rescue File::NotFoundError
      nil
    rescue ex : File::Error
      raise Error.new("the session file #{@path} cannot be removed: #{ex.message}")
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

    # Asks for the passphrase to encrypt with, when the environment has none
    # and there is a terminal to type on. An empty answer keeps it plain.
    def ask_passphrase : Nil
      return if @passphrase

      answer = ask("Passphrase to encrypt the session file (empty for none): ")
      return unless answer

      again = ask("Again: ")
      unless answer == again
        raise Error.new("the passphrases do not match: run 'drarctl auth login' again")
      end

      @passphrase = answer
    end

    # Refuses to replace an encrypted file with a plain one just because no
    # passphrase was offered: signing in again must not quietly drop encryption.
    def refuse_downgrade : Nil
      return if @passphrase || !encrypted?

      raise Error.new("the session file #{@path} is encrypted: set #{ENV_PASSPHRASE} to sign in again")
    end

    private def contents : String?
      info = File.info?(@path, follow_symlinks: false)
      return unless info

      # A token file is read only when it is a regular file of ours: a symlink
      # or another user's file in a shared temporary directory is not one.
      unless info.file? && info.owner_id == LibC.getuid.to_s
        raise Error.new("the session file #{@path} is not yours: remove it")
      end

      # The file holds bearer tokens. A mode wider than 0600 is somebody else's
      # change; tighten it rather than keep reading it, and carry on.
      unless (info.permissions.value & 0o077) == 0
        begin
          File.chmod(@path, 0o600)
        rescue ex : File::Error
          Log.debug { "the session file could not be tightened to 0600: #{ex.message}" }
        end
      end

      File.read(@path)
    rescue ex : File::Error
      raise Error.new("the session file #{@path} cannot be read: #{ex.message}")
    end

    private def parse(text : String) : JSON::Any
      JSON.parse(text)
    end

    private def encrypted?(json : JSON::Any) : Bool
      !json.as_h?.try(&.["drarctl_session"]?).nil?
    end

    # The JSON envelope around *payload*, or `nil` when there is no passphrase.
    private def seal(payload : String) : String?
      passphrase = @passphrase
      return unless passphrase

      salt = Random::Secure.random_bytes(SALT_SIZE)
      iv = Random::Secure.random_bytes(IV_SIZE)
      cipher = cipher(:encrypt, passphrase, salt, iv)

      sealed = IO::Memory.new
      sealed.write(cipher.update(payload))
      sealed.write(cipher.final)

      envelope(sealed.to_slice, cipher.gcm_tag, salt, iv)
    end

    private def envelope(data : Bytes, tag : Bytes, salt : Bytes, iv : Bytes) : String
      JSON.build do |json|
        json.object do
          json.field "drarctl_session", VERSION
          json.field "cipher", CIPHER
          json.field "kdf", KDF
          json.field "iterations", ITERATIONS
          json.field "salt", Base64.strict_encode(salt)
          json.field "iv", Base64.strict_encode(iv)
          json.field "tag", Base64.strict_encode(tag)
          json.field "data", Base64.strict_encode(data)
        end
      end
    end

    private def decrypt(envelope : JSON::Any) : String
      verify_envelope(envelope)

      passphrase = @passphrase || ask("Session passphrase: ")
      unless passphrase
        raise Error.new(
          "the session file #{@path} is encrypted: set #{ENV_PASSPHRASE}, or run it on a terminal",
        )
      end

      salt = decode(envelope, "salt")
      iv = decode(envelope, "iv")
      tag = decode(envelope, "tag")

      cipher = cipher(:decrypt, passphrase, salt, iv, iterations(envelope))
      cipher.gcm_tag = tag

      opened = IO::Memory.new
      opened.write(cipher.update(decode(envelope, "data")))
      opened.write(cipher.final)
      text = opened.to_s

      # Keep what unlocked the file: a later write must seal it again with the
      # same passphrase instead of falling back to plain JSON.
      @passphrase = passphrase
      text
    rescue OpenSSL::Cipher::Error
      raise Error.new("the session file #{@path} could not be decrypted: the passphrase is wrong")
    end

    # Refuses an envelope this build cannot open, instead of reporting a wrong
    # passphrase for it.
    private def verify_envelope(envelope : JSON::Any) : Nil
      # `Int64`, so an envelope carrying a number bigger than an `Int32` is a
      # mismatch rather than an overflow.
      version = envelope["drarctl_session"]?.try(&.as_i64?)
      cipher = envelope["cipher"]?.try(&.as_s?)
      kdf = envelope["kdf"]?.try(&.as_s?)

      return if version == VERSION.to_i64 && cipher == CIPHER && kdf == KDF

      raise Error.new("the session file #{@path} was written by another drarctl: remove it and sign in again")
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

    private def key(passphrase : String, salt : Bytes, iterations : Int32 = ITERATIONS) : Bytes
      OpenSSL::PKCS5.pbkdf2_hmac(passphrase, salt, iterations, OpenSSL::Algorithm::SHA256, KEY_SIZE)
    end

    private def decode(envelope : JSON::Any, name : String) : Bytes
      text = envelope[name]?.try(&.as_s?)
      raise ArgumentError.new("the envelope has no #{name}") unless text

      Base64.decode(text)
    end

    private def atomic_write(text : String) : Nil
      temporary = "#{@path}.#{Process.pid}.#{Random::Secure.hex(4)}.tmp"

      begin
        File.open(temporary, "w", 0o600) do |handle|
          handle.print(text)
          handle.flush
          handle.fsync
        end
        File.chmod(temporary, 0o600)
        File.rename(temporary, @path)
      rescue ex : File::Error
        File.delete?(temporary)
        raise Error.new("the session file #{@path} cannot be written: #{ex.message}")
      end
    end

    private def ensure_directory : Nil
      directory = File.dirname(@path)
      info = File.info?(directory, follow_symlinks: false)
      return verify_directory(directory, info) if info

      Dir.mkdir_p(directory, 0o700)
      # `mkdir` applies the umask, and a directory this program created is worth
      # 0700 whatever the shell's mask was.
      File.chmod(directory, 0o700)
    rescue ex : File::Error
      raise Error.new("the session directory #{directory} cannot be created: #{ex.message}")
    end

    # A directory that was already there is used as it is: it may be `$HOME` or
    # a checkout, and a token file is not a reason to chmod somebody's tree.
    # Only the file inside is forced to 0600.
    private def verify_directory(directory : String, info : File::Info?) : Nil
      return if info.try(&.type.directory?) && info.try(&.owner_id) == LibC.getuid.to_s

      raise Error.new(
        "the session directory #{directory} is not a directory of yours: " \
        "point #{ENV_PATH} at a file under a directory you own",
      )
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
