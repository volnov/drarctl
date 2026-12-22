require "../../resource"

module Drar
  module CLI
    register_resource Resource.new("printers", "List the printers registered on the account, and add, change status or delete them")
  end
end
