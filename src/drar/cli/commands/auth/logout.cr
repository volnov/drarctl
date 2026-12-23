require "../../command"

module Drar
  module CLI
    # Revokes the session's token when the API accepts it and forgets the
    # tokens either way.
    class AuthLogout < Command
      getter resource : String = "auth"
      getter action : String = "logout"
      getter summary : String = "Sign out and forget the tokens"

      # The answer is plain text, not a formatted record.
      def formats_output? : Bool
        false
      end

      def run(options : Options, output : IO) : Int32
        removed = options.client.logout!
        output.puts "Signed out."

        unless removed
          options.error.puts "drarctl: the tokens were forgotten, but the session file is still on disk."
        end

        EXIT_SUCCESS
      end
    end

    register AuthLogout.new
  end
end
