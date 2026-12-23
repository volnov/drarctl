require "option_parser"

require "./flag"

module Drar
  module CLI
    # The flags one command declared, as one run passed them, under the long
    # name without the dashes: `--page` is `"page"`.
    #
    # The bag belongs to the run — `Options#flags` — so a flag one run passed
    # does not reach the next.
    class Flags
      @declared : Set(String) = Set(String).new
      @values : Hash(String, String) = Hash(String, String).new
      @variables : Hash(String, String) = Hash(String, String).new
      @spellings : Array(Tuple(String, String)) = [] of Tuple(String, String)

      def initialize(@env : Hash(String, String) = ENV.to_h)
      end

      # Every flag declared so far, as its `OptionParser` spelling and the
      # text the help shows for it. Shell completion reads this.
      def spellings : Array(Tuple(String, String))
        @spellings.dup
      end

      # Declares *flag* on *parser*.
      def on(parser : OptionParser, flag : Flag) : Nil
        remember flag.spelling, flag.description
        @declared << flag.name
        flag.env.try { |variable| @variables[flag.name] = variable }

        parser.on(flag.spelling, flag.description) { |value| self[flag.name] = value }
      end

      # Declares the flag *spelling* writes, under *description*, for a flag
      # only one command has any use for.
      def on(parser : OptionParser, spelling : String, description : String) : Nil
        on parser, Flag.new(spelling, description)
      end

      # Declares *short* and *long* as one flag, held under *name* (the long
      # spelling's name by default), so `-S` and `--search` read the same value.
      def on(
        parser : OptionParser,
        short : String,
        long : String,
        description : String,
        name : String? = nil,
      ) : Nil
        flag_name = name || long.lchop("--").split(/[= ]/).first
        @declared << flag_name
        remember short, description
        remember long, description
        parser.on(short, long, description) { |value| self[flag_name] = value }
      end

      # Remembers one flag spelling for shell completion.
      def remember(spelling : String, description : String) : Nil
        @spellings << {spelling, description}
      end

      # Records what *name* was passed as.
      def []=(name : String, value : String) : String
        @declared << name
        @values[name] = value
      end

      # What *name* was passed as: `nil` when it was not passed, and `""` when
      # it was passed with nothing in it.
      #
      # A flag that was not passed reads the variable it named, if it named one.
      def [](name : String) : String?
        raise KeyError.new("no flag is declared as #{name.inspect}") unless @declared.includes?(name)
        return @values[name] if @values.has_key?(name)

        @variables[name]?.try { |variable| @env[variable]?.presence }
      end

      def [](flag : Flag) : String?
        self[flag.name]
      end

      # What *name* was passed as, or `nil` when no command declared it.
      def []?(name : String) : String?
        return unless @declared.includes?(name)

        self[name]
      end

      def set?(name : String) : Bool
        !self[name].nil?
      end

      def given?(name : String) : Bool
        !self[name].presence.nil?
      end

      # Whether *name* was declared by this run's command.
      def declared?(name : String) : Bool
        @declared.includes?(name)
      end

      # What *name* was passed on the command line, or `nil` when it was not
      # passed or only came from its environment variable.
      def passed_value(name : String) : String?
        @values[name]?
      end

      # *name* split on its commas, the blank entries dropped.
      def list(name : String) : Array(String)
        value = self[name]
        return [] of String unless value

        value.split(",").map(&.strip).reject(&.empty?)
      end
    end
  end
end
