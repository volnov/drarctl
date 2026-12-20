require "../../command"

module Drar
  module CLI
    class PrintersDelete < Command
      getter resource : String = "printers"
      getter action : String = "delete"
      getter summary : String = "Delete a printer"
      getter arity : Arity = Arity::One

      def run(options : Options, output : IO) : Int32
        id = options.arguments.first
        options.client.delete_printer(id)
        options.formatter.single output, Record{"id" => id}

        EXIT_SUCCESS
      end
    end

    register PrintersDelete.new
  end
end
