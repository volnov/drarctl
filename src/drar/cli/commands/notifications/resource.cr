require "../../resource"

module Drar
  module CLI
    register_resource Resource.new("notifications", "List, read and answer notifications, and manage their settings")
  end
end
