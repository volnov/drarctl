require "../../resource"

module Drar
  module CLI
    register_resource Resource.new("fulfillment-requests", "List, get, create, update, cancel, archive, attach or remove the account's fulfillment requests and quality check images")
  end
end
