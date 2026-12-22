require "file_utils"
require "random/secure"

require "../cli"
require "../fake"

module Drar
  module CLI
    # :nodoc:
    #
    # What the CLI tests share: the in-process harness and a fake API server.
    module TestHelper
      # Runs one invocation in process and returns the code, stdout and stderr.
      #
      # *session* is what the run signs in with; without one it is built from
      # `DRAR_ACCESS_TOKEN` in *env*. *input* is what `auth login` reads from.
      def run_cli(
        args : Array(String),
        env : Hash(String, String) = Hash(String, String).new,
        commands : Array(Command) = COMMANDS,
        input : IO = IO::Memory.new,
        session : Session? = nil,
        output : IO = IO::Memory.new,
      ) : {Int32, String, String}
        error = IO::Memory.new
        code = Drar::CLI.run(args, output, error, env, commands, input, session || Session.from_env(env))
        output.flush
        printed = output.is_a?(IO::Memory) ? output.to_s : ""

        {code, printed, error.to_s}
      end

      # Cache directories handed out in this test, keyed by the server they
      # belong to, so repeated calls for one server agree while a new server
      # always gets a fresh directory.
      @cache_dirs : Hash(Drar::Fake::Server, String)?

      # The cache directory a run against *server* uses. It is unique per
      # server instance, so a test never reads or writes the real user cache,
      # and two runs against the same server share one.
      def cache_dir(server : Drar::Fake::Server) : String
        dirs = @cache_dirs ||= Hash(Drar::Fake::Server, String).new
        dirs[server] ||= File.join(Dir.tempdir, "drarctl-test-cache-#{Process.pid}-#{Random::Secure.hex(8)}")
      end

      # The environment that points a run at *server*, signed in with *token*.
      def api_env(server : Drar::Fake::Server, token : String = server.access_token) : Hash(String, String)
        {
          "DRAR_API_URL"      => server.api_url,
          "DRAR_ACCESS_TOKEN" => token,
          "DRAR_CACHE_DIR"    => cache_dir(server),
        }
      end

      # The environment that points a signed-out run at *server*.
      def signed_out_env(server : Drar::Fake::Server) : Hash(String, String)
        {"DRAR_API_URL" => server.api_url}
      end

      # Runs the block with a fake server, closing it afterwards and removing
      # the cache directory the runs against it used.
      def with_server(&)
        Drar::Fake::Server.run do |server|
          yield server
        ensure
          if dirs = @cache_dirs
            FileUtils.rm_rf(dirs[server]) if dirs.has_key?(server)
          end
        end
      end
    end
  end
end
