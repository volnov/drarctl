# The resources the `drarctl` binary ships with: one `require` per resource.
#
# Requiring a file registers its resource and its actions, so this list is the
# whole answer to what the dispatcher can resolve.

require "./commands/auth"
require "./commands/requests"
require "./commands/printers"
require "./commands/printer_manufacturers"
require "./commands/printer_models"
require "./commands/fulfillment_requests"
require "./commands/fulfillment_reports"
require "./commands/discussion_threads"
require "./commands/discussion_answers"
require "./commands/discussion_comments"
require "./commands/notifications"
