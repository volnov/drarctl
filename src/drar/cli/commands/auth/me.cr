require "../../command"

module Drar
  module CLI
    # Shows who the current token belongs to.
    class AuthMe < Command
      getter resource : String = "auth"
      getter action : String = "me"
      getter summary : String = "Show the signed-in account and its scopes"

      def run(options : Options, output : IO) : Int32
        options.formatter.single output, Fields.record(Fields.unwrap(options.client.me))

        EXIT_SUCCESS
      end
    end

    register AuthMe.new
  end
end
