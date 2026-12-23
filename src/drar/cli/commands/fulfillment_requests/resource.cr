require "../../resource"

module Drar
  module CLI
    register_resource Resource.new("fulfillment-requests", "List, get, create, update or cancel the account's fulfillment requests")
  end
end
