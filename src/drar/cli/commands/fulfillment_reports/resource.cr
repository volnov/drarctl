require "../../resource"

module Drar
  module CLI
    register_resource Resource.new("fulfillment-reports", "List, get, create, update, attach or remove the account's fulfillment reports and images")
  end
end
