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

    # How hard PBKDF2 works, and how long the salt, IV and key are.
    ITERATIONS = 210_000
    SALT_SIZE  =      16
    IV_SIZE    =      12
    KEY_SIZE   =      32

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
      return json unless encrypted?(json)

      JSON.parse(decrypt(json))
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

    # Asks for the passphrase to encrypt with, when the environment has none
    # and there is a terminal to type on. An empty answer keeps it plain.
    def ask_passphrase : Nil
      return if @passphrase

      @passphrase = ask("Passphrase to encrypt the session file (empty for none): ")
    end

    private def contents : String?
      return unless File.exists?(@path)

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
      passphrase = @passphrase || ask("Session passphrase: ")
      raise Error.new("the session file #{@path} is encrypted: set #{ENV_PASSPHRASE}") unless passphrase

      salt = decode(envelope, "salt")
      iv = decode(envelope, "iv")
      tag = decode(envelope, "tag")

      cipher = cipher(:decrypt, passphrase, salt, iv)
      cipher.gcm_tag = tag

      opened = IO::Memory.new
      opened.write(cipher.update(decode(envelope, "data")))
      opened.write(cipher.final)
      opened.to_s
    rescue OpenSSL::Cipher::Error
      raise Error.new("the session file #{@path} could not be decrypted: the passphrase is wrong")
    end

    private def cipher(mode : Symbol, passphrase : String, salt : Bytes, iv : Bytes) : OpenSSL::Cipher
      cipher = OpenSSL::Cipher.new(CIPHER)
      mode == :encrypt ? cipher.encrypt : cipher.decrypt
      cipher.key = key(passphrase, salt)
      cipher.iv = iv
      cipher
    end

    private def key(passphrase : String, salt : Bytes) : Bytes
      OpenSSL::PKCS5.pbkdf2_hmac(passphrase, salt, ITERATIONS, OpenSSL::Algorithm::SHA256, KEY_SIZE)
    end

    private def decode(envelope : JSON::Any, name : String) : Bytes
      text = envelope[name]?.try(&.as_s?)
      raise ArgumentError.new("the envelope has no #{name}") unless text

      Base64.decode(text)
    end

    private def atomic_write(text : String) : Nil
      temporary = "#{@path}.#{Process.pid}.tmp"
      File.write(temporary, text, perm: 0o600)
      File.chmod(temporary, 0o600)
      File.rename(temporary, @path)
    rescue ex : File::Error
      raise Error.new("the session file #{@path} cannot be written: #{ex.message}")
    end

    private def ensure_directory : Nil
      directory = File.dirname(@path)
      info = File.info?(directory, follow_symlinks: false)
      return verify_directory(directory, info) if info

      Dir.mkdir_p(directory, 0o700)
    rescue ex : File::Error
      raise Error.new("the session directory #{directory} cannot be created: #{ex.message}")
    end

    private def verify_directory(directory : String, info : File::Info?) : Nil
      return if info.try(&.type.directory?) && info.try(&.owner_id) == LibC.getuid.to_s

      raise Error.new("the session directory #{directory} is not yours: remove it, or set #{ENV_PATH}")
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
