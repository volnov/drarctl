require "../../resource"

module Drar
  module CLI
    register_resource Resource.new("fulfillment-reports", "List, get, create or update the account's fulfillment reports")
  end
end
