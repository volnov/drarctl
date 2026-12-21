require "../../resource"

module Drar
  module CLI
    register_resource Resource.new("discussion-answers", "List, get, create, update, delete, like or dislike answers to discussion threads")
  end
end
