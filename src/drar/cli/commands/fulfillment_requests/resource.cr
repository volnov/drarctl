require "../../resource"

module Drar
  module CLI
    register_resource Resource.new("fulfillment-requests", "List and get the account's fulfillment requests")
  end
end
