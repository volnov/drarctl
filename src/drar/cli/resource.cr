module Drar
  module CLI
    # One `drarctl <resource>`: the word on the command line and the one line
    # the program help shows for it.
    class Resource
      getter name : String
      getter summary : String

      def initialize(@name : String, @summary : String)
      end
    end
  end
end
