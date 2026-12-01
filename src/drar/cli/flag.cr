module Drar
  module CLI
    # One flag a command declares, spelled once so that every command wanting
    # it reads the same word and the same environment variable.
    struct Flag
      # The long `OptionParser` spelling, with its value or without.
      getter spelling : String

      # The line the help shows for the flag.
      getter description : String

      # The name `Flags` holds the flag under, read off the spelling.
      getter name : String

      # The environment variable the flag falls back to, or `nil`.
      getter env : String?

      def initialize(@spelling : String, description : String, @env : String? = nil)
        @name = @spelling.lchop("--").split(/[= ]/).first
        @description = env ? "#{description} (#{env})" : description
      end

      # The flag as it is written on the command line, without its value.
      def to_s(io : IO) : Nil
        io << "--" << name
      end
    end
  end
end
