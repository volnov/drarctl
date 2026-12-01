# The formats the `--format` flag accepts: one file per format, each
# registering nothing — `Formatter.for?` is what names them.

require "./formatter"
require "./formatters/text"
require "./formatters/json"
require "./formatters/markdown"
