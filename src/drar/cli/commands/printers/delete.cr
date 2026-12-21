require "../../command"

module Drar
  module CLI
    # Deletes a printer and prints the id it removed.
    class PrintersDelete < Command
      getter resource : String = "printers"
      getter action : String = "delete"
      getter summary : String = "Delete a printer"
      getter arity : Arity = Arity::One
      getter usage_arguments : String = "<id>"

      def examples : Array(String)
        [
          "drarctl printers delete 7",
        ]
      end

      def run(options : Options, output : IO) : Int32
        id = id_argument(options)
        options.client.delete_printer(id)
        options.formatter.single output, Record{"id" => id}

        EXIT_SUCCESS
      end
    end

    register PrintersDelete.new
  end
end
