module Drar
  # The version of this shard, kept in step with `version` in `shard.yml`.
  VERSION = "0.1.0"

  # The OS this binary was built for, in the Go-style names used by the
  # User-Agent.
  {% if flag?(:linux) %}
    OS = "linux"
  {% elsif flag?(:darwin) %}
    OS = "darwin"
  {% elsif flag?(:win32) %}
    OS = "windows"
  {% elsif flag?(:freebsd) %}
    OS = "freebsd"
  {% elsif flag?(:openbsd) %}
    OS = "openbsd"
  {% elsif flag?(:dragonfly) %}
    OS = "dragonfly"
  {% else %}
    OS = "unknown"
  {% end %}

  # The CPU architecture this binary was built for, in the Go-style names used
  # by the User-Agent.
  {% if flag?(:x86_64) %}
    ARCH = "amd64"
  {% elsif flag?(:aarch64) %}
    ARCH = "arm64"
  {% elsif flag?(:arm) %}
    ARCH = "arm"
  {% elsif flag?(:i386) %}
    ARCH = "386"
  {% else %}
    ARCH = "unknown"
  {% end %}

  # `linux/amd64`, `darwin/arm64`, and so on.
  PLATFORM = "#{OS}/#{ARCH}"

  # What every request sends as its `User-Agent`: `drarctl/v0.1.0 (linux/amd64)`.
  def self.user_agent : String
    "drarctl/v#{VERSION} (#{PLATFORM})"
  end

  # Set commit and build date via compile-time flags `-Ddrar_commit=` and
  # `-Ddrar_build_date=`.
  {% if commit = flag?(:drar_commit) %}
    COMMIT = {{ commit.is_a?(StringLiteral) ? commit : "" }}
  {% else %}
    COMMIT = ""
  {% end %}

  {% if date = flag?(:drar_build_date) %}
    BUILD_DATE = {{ date.is_a?(StringLiteral) ? date : "" }}
  {% else %}
    BUILD_DATE = ""
  {% end %}

  # `VERSION` with what the build recorded: `0.1.0-ecfd43b`, `0.1.0 (2026-10-11)`, or `0.1.0`.
  def self.version_string : String
    string = COMMIT.empty? ? VERSION : "#{VERSION}-#{COMMIT}"
    BUILD_DATE.empty? ? string : "#{string} (#{BUILD_DATE})"
  end
end
