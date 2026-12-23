require "../../resource"

module Drar
  module CLI
    register_resource Resource.new("fulfillment-reports", "List, get or create the account's fulfillment reports")
  end
end
