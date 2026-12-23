require "../command"

module Drar
  module CLI
    # Shared flag readers for the discussion actions that change one record.
    abstract class DiscussionCommand < Command
      # Every one-record action takes the record id.
      def arity : Arity
        Arity::One
      end

      # A one-record action names the id it takes.
      def usage_arguments : String
        arity.one? ? "<id>" : super
      end

      # The id argument, as the positive number the API takes.
      def id(options : Options) : String
        id_argument(options)
      end

      # Discussion payload keys are their flags with underscores turned into
      # dashes. The formatter drops the ones the command did not declare.
      def field_flag(field : String) : String?
        field.tr("_", "-")
      end

      # The value *name* was passed as, refusing an empty one.
      def value(options : Options, name : String) : String
        text = options.flags[name].to_s
        raise UsageError.new("--#{name} needs a value") if text.empty?

        text
      end

      # The value *name* was passed as, or `nil` when it was not passed.
      def optional_value(options : Options, name : String) : String?
        return unless options.flags.set?(name)

        value(options, name)
      end

      # The value *name* must be passed as.
      def required(options : Options, name : String) : String
        text = options.flags[name]
        raise UsageError.new("#{resource} #{action} needs --#{name}") if text.nil?
        raise UsageError.new("--#{name} needs a value") if text.empty?

        text
      end

      # Reports every one of *names* that was not passed, all at once.
      def require_flags(options : Options, *names : String) : Nil
        missing = names.select { |name| options.flags[name].nil? }.map { |name| "--#{name}" }
        return if missing.empty?

        raise UsageError.new("#{resource} #{action} needs #{missing.join(", ")}")
      end

      # The value *name* must be passed as, checked against *allowed*.
      def required_choice(options : Options, name : String, allowed : Array(String)) : String
        text = required(options, name)
        return text if allowed.includes?(text)

        raise UsageError.new("--#{name} must be one of #{allowed.join(", ")}")
      end

      # The positive number *name* was passed as, or `nil`.
      def positive(options : Options, name : String) : Int64?
        return unless options.flags.set?(name)

        number = value(options, name).to_i64?
        raise UsageError.new("--#{name} needs a positive number") unless number && number > 0

        number
      end

      # The positive number *name* must be passed as.
      def required_positive(options : Options, name : String) : Int64
        number = required(options, name).to_i64?
        raise UsageError.new("--#{name} needs a positive number") unless number && number > 0

        number
      end

      # The value *name* was passed as, checked against *allowed*.
      def choice(options : Options, name : String, allowed : Array(String)) : String?
        return unless options.flags.set?(name)

        text = value(options, name)
        return text if allowed.includes?(text)

        raise UsageError.new("--#{name} must be one of #{allowed.join(", ")}")
      end

      # The boolean *name* was passed as: true for a bare flag or `true`,
      # false for `false`, and `nil` when it was not passed.
      def boolean(options : Options, name : String) : Bool?
        text = options.flags[name]
        return if text.nil?
        return true if text.empty? || text == "true"
        return false if text == "false"

        raise UsageError.new("--#{name} must be true or false")
      end

      # Writes the id of the record an action touched.
      def print_id(options : Options, output : IO, id : String?) : Nil
        options.formatter.single output, Record{"id" => id}
      end
    end
  end
end
