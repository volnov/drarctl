require "../../resource"

module Drar
  module CLI
    register_resource Resource.new("fulfillment-requests", "List, get or update the account's fulfillment requests")
  end
end
