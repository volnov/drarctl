require "../../resource"

module Drar
  module CLI
    register_resource Resource.new("fulfillment-reports", "List and get the account's fulfillment reports")
  end
end
