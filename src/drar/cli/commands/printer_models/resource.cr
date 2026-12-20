require "../../resource"

module Drar
  module CLI
    register_resource Resource.new("printer-models", "List known printer models")
  end
end
