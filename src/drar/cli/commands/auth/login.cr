require "../../command"

module Drar
  module CLI
    # Signs in with the OAuth 2.0 Device Authorization Grant.
    #
    # It prints the code and link on stderr, so stdout carries only the `me`
    # record the run ends with, and polls until the user approves or the code
    # expires.
    class AuthLogin < Command
      getter resource : String = "auth"
      getter action : String = "login"
      getter summary : String = "Sign in with the OAuth device flow"

      def examples : Array(String)
        [
          "drarctl auth login --client-id=<uuid>",
          "drarctl auth login --client-id=<uuid> --scope=\"user read:requests read:printers\"",
        ]
      end

      def setup(parser : OptionParser, flags : Flags) : Nil
        flags.on parser, Flag.new("--client-id=UUID", "OAuth client id", env: Options::ENV_CLIENT_ID)
        flags.on parser, Flag.new("--scope=SCOPES", "Scopes auth login asks for", env: Options::ENV_SCOPE)
      end

      def run(options : Options, output : IO) : Int32
        formatter = options.formatter
        client_id = resolve_client_id(options)
        # Asked before the flow starts, so a mistyped passphrase costs a retype
        # rather than another trip through the cabinet.
        options.session.file.try do |file|
          file.ask_passphrase
          file.refuse_downgrade
        end
        device = options.client.start_device_flow(client_id, options.scope)

        options.error.puts device.message if device.message
        options.error.puts "Open #{device.verification_uri}"
        options.error.puts "and confirm the code #{device.user_code}."
        options.error.puts "Or open #{device.complete_link}"
        options.error.puts "Waiting for approval..."

        interval = device.interval
        tokens = await(options, client_id, device, interval)
        # A fresh sign-in is a fresh session: do not keep a refresh token from
        # whatever account was signed in before.
        options.session.clear
        options.session.store(tokens.access_token, tokens.refresh_token, tokens.expires_in, client_id)

        formatter.single output, Fields.record(Fields.unwrap(options.client.me))

        EXIT_SUCCESS
      end

      # Polls until the user approves, backing off by a second each time the
      # API asks for it, and stops when the code's lifetime runs out.
      private def await(options : Options, client_id : String, device : DeviceCode, interval : Int32) : Tokens
        current = interval
        deadline = Time.instant + device.expires_in.seconds

        loop do
          if Time.instant >= deadline
            raise Drar::Error.new("the code expired: run 'drarctl auth login' again")
          end

          sleep current.seconds if current > 0

          begin
            return options.client.poll_token(device.device_code, client_id)
          rescue ex : Drar::OAuthError
            case ex.code
            when "authorization_pending"
              next
            when "slow_down"
              current += 1
            when "access_denied", "authorization_declined"
              raise Drar::Error.new("the sign-in was denied")
            when "expired_token", "invalid_grant"
              # Authly reports a spent device code as `invalid_grant`.
              raise Drar::Error.new("the code expired or was refused: run 'drarctl auth login' again")
            when "invalid_scope"
              reason = ex.description.presence || ex.code
              raise Drar::Error.new("the API rejected the requested scope #{options.scope.inspect}: #{reason}")
            else
              raise ex
            end
          end
        end
      end

      # The client id from the flag or variable, or a prompt when a terminal
      # is there to answer.
      private def resolve_client_id(options : Options) : String
        id = options.client_id
        return id if id

        input = options.input
        unless input.is_a?(IO::FileDescriptor) && input.tty?
          raise UsageError.new("--client-id is required (or DRAR_CLIENT_ID)")
        end

        options.error.print "OAuth client id: "
        options.error.flush
        answer = input.gets.try(&.strip).presence
        raise UsageError.new("--client-id is required (or DRAR_CLIENT_ID)") unless answer

        answer
      end
    end

    register AuthLogin.new
  end
end
