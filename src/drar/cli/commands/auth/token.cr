require "../../command"

module Drar
  module CLI
    # Prints the current access token, for scripts.
    #
    # It refreshes an expired token when the session can, and writes nothing
    # but the token to stdout.
    class AuthToken < Command
      getter resource : String = "auth"
      getter action : String = "token"
      getter summary : String = "Print the current access token, unmasked, for scripting"

      def run(options : Options, output : IO) : Int32
        output.puts printable(current_token(options))

        EXIT_SUCCESS
      end

      # A token that is one line of printable text: anything else would break
      # the pipe or inject terminal control sequences.
      private def printable(token : String) : String
        if token.each_char.any?(&.control?)
          raise Drar::Error.new("the stored access token is not printable: run 'drarctl auth login'")
        end

        token
      end

      # The session's usable access token, refreshed first when it expired or
      # is the part that was lost.
      private def current_token(options : Options) : String
        session = options.session

        if session.expired?
          unless session.refreshable?
            raise Drar::MissingCredentialError.new("the session expired: run 'drarctl auth login'")
          end
          options.client.refresh!
        elsif session.access_token.nil? && session.refreshable?
          options.client.refresh!
        end

        session.access_token!
      end
    end

    register AuthToken.new
  end
end
