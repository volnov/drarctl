require "../../resource"

module Drar
  module CLI
    register_resource Resource.new("requests", "List and get the requests available to the account")
  end
end
