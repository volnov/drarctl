require "../../resource"

module Drar
  module CLI
    register_resource Resource.new("printer-manufacturers", "List printer manufacturers")
  end
end
