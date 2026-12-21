require "../../resource"

module Drar
  module CLI
    register_resource Resource.new("discussion-comments", "List, get, create, update, delete, like or dislike comments and reviews")
  end
end
