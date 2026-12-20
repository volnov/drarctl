require "option_parser"

require "../client"
require "./flags"
require "./formatters"

module Drar
  module CLI
    # One `drarctl <resource> <action>` pair.
    abstract class Command
      # What a command takes after `drarctl <resource> <action>`, flags aside.
      enum Arity
        None
        One
        List
      end

      abstract def resource : String

      abstract def action : String

      abstract def summary : String

      # How many arguments the command takes, `Arity::None` unless overridden.
      def arity : Arity
        Arity::None
      end

      # Does the work and returns the exit code.
      abstract def run(options : Options, output : IO) : Int32

      # Declares the command's own flags on *parser*.
      def setup(parser : OptionParser, flags : Flags) : Nil
      end

      # Example invocations the help shows under EXAMPLES.
      def examples : Array(String)
        [] of String
      end
    end
  end
end
