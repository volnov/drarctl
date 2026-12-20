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
        data = Fields.unwrap(json)
        record = Fields.record(data)

        if specs = data.as_h?.try { |hash| hash["product_print_specs"]? }
          entries = Fields.print_specs(specs)
          if entries.empty?
            record.delete("product_print_specs")
          else
            record["product_print_specs"] = entries
          end
        end

        options.formatter.single output, record

        EXIT_SUCCESS
      end
    end

    register RequestsGet.new
  end
end
