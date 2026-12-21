require "../../resource"

module Drar
  module CLI
    register_resource Resource.new("discussion-threads", "List, get, create, update, delete, like or dislike discussion threads")
  end
end
