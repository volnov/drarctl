require "../../command"

module Drar
  module CLI
    # Shows every field of one request.
    class RequestsGet < Command
      getter resource : String = "requests"
      getter action : String = "get"
      getter summary : String = "Get one request"
      getter arity : Arity = Arity::One

      def run(options : Options, output : IO) : Int32
        id = options.arguments.first
        json = options.client.request(id)

        options.formatter.single output, Fields.record(Fields.unwrap(json))

        EXIT_SUCCESS
      end
    end

    register RequestsGet.new
  end
end
