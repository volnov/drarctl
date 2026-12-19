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

      # The environment that points a run at *server*, signed in with *token*.
      def api_env(server : Drar::Fake::Server, token : String = server.access_token) : Hash(String, String)
        {
          "DRAR_API_URL"      => server.api_url,
          "DRAR_ACCESS_TOKEN" => token,
        }
      end

      # The environment that points a signed-out run at *server*.
      def signed_out_env(server : Drar::Fake::Server) : Hash(String, String)
        {"DRAR_API_URL" => server.api_url}
      end

      # Runs the block with a fake server, closing it afterwards.
      def with_server(&)
        Drar::Fake::Server.run { |server| yield server }
      end
    end
  end
end
