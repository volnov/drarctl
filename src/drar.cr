# Listed one by one rather than `require "./drar/*"`, because the glob also
# matches the co-located `*_test.cr` files and would run this library's tests
# inside the program that requires it.
require "./drar/version"
require "./drar/error"
require "./drar/session_file"
require "./drar/session"
require "./drar/cache"
require "./drar/dictionary"
require "./drar/client"

module Drar
  # The public DrukArmy API. The CLI points here unless `--api-url` or
  # `DRAR_API_URL` says otherwise.
  DEFAULT_API_URL = "https://api.drukarmy.org.ua"

  # The DrukArmy web app. `--web` opens a list here unless `DRAR_WEB_URL` says
  # otherwise.
  DEFAULT_WEB_URL = "https://app.drukarmy.org.ua"

  # The scopes `auth login` asks for unless `--scope` or `DRAR_SCOPE` says
  # otherwise. `read:printers` is what `printers list` needs.
  DEFAULT_SCOPE = "user read:requests read:printers manage:printers manage:requests"
end
