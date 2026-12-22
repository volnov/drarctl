require "../../resource"

module Drar
  module CLI
    register_resource Resource.new("notifications", "List, get and read notifications")
  end
end
