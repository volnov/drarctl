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

      # The page a list command reads, from `--page` or one.
      def page_number(options : Options) : Int32
        positive(options, "page", 1)
      end

      # The page size a list command reads, from `--per-page` or 25.
      def page_size(options : Options) : Int32
        positive(options, "per-page", 25)
      end

      private def positive(options : Options, name : String, default : Int32) : Int32
        value = options.flags[name]
        return default if value.nil?

        number = value.to_i32?
        raise UsageError.new("--#{name} needs a positive number") unless number && number > 0

        number
      end
    end
  end
end
