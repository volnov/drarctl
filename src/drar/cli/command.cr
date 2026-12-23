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

      # Whether the command renders a record through `--format`. A command
      # that answers in plain text does not, so a bad format cannot stop it.
      def formats_output? : Bool
        true
      end

      # The arguments the usage line shows after the action, flags aside.
      #
      # Empty when the command takes none. A command that names what it takes
      # overrides this with the bare text, such as `<id>`.
      def usage_arguments : String
        case arity
        in .none? then ""
        in .one?  then "<argument>"
        in .list? then "<argument>..."
        end
      end

      # Does the work and returns the exit code.
      abstract def run(options : Options, output : IO) : Int32

      # Declares the command's own flags on *parser*.
      def setup(parser : OptionParser, flags : Flags) : Nil
      end

      # The CLI flag that sets the API field *field*, or `nil` when no flag
      # does. It maps a server validation error back to what the user typed.
      def field_flag(field : String) : String?
        nil
      end

      # The positive integer id named by the command's first argument, as a
      # plain decimal.
      #
      # Raises `UsageError` before any request when it is missing, not a
      # number, or not positive.
      def id_argument(options : Options) : String
        value = options.arguments.first?
        number = value.try(&.to_i64?)
        unless value && number && number > 0
          raise UsageError.new("#{resource} #{action} id needs a positive number")
        end

        number.to_s
      end

      # Runs the block, adding *hint* to a 404 the API answered with.
      #
      # A bare "Not Found" hides both a record the account cannot see and a
      # token without the write scope, so the caller says what it can mean.
      def explain_not_found(hint : String, & : -> JSON::Any) : JSON::Any
        yield
      rescue ex : ClientError
        raise ex unless ex.response.try(&.status.not_found?)

        raise ClientError.new(
          "#{ex.message}\n#{hint}",
          cause: ex,
          response: ex.response,
          field_errors: ex.field_errors,
        )
      end

      # Example invocations the help shows under EXAMPLES.
      def examples : Array(String)
        [] of String
      end
    end
  end
end
