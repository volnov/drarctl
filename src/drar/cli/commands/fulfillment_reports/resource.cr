require "../../resource"

module Drar
  module CLI
    register_resource Resource.new("fulfillment-reports", "List, get, create, update, upload or remove the account's fulfillment reports and images")
  end
end
