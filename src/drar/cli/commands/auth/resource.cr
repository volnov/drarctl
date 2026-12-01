require "../../resource"

module Drar
  module CLI
    register_resource Resource.new("auth", "Sign in, inspect the session and sign out")
  end
end
