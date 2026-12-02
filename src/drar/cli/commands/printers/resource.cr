require "../../resource"

module Drar
  module CLI
    register_resource Resource.new("printers", "List the printers registered on the account")
  end
end
