require "../../list_command"
require "./records"

module Drar
  module CLI
    # Lists the account's notifications one page at a time.
    class NotificationsList < ListCommand
      include NotificationRecords

      getter resource : String = "notifications"
      getter action : String = "list"
      getter summary : String = "List the account's notifications"

      def examples : Array(String)
        [
          "drarctl notifications list",
          "drarctl notifications list --unread",
          "drarctl notifications list --limit=10",
        ]
      end

      def web_path(options : Options) : String
        "/notifications"
      end

      def validate(options : Options) : Nil
        page_number(options)
        page_size(options)
        unread?(options)
      end

      # The API takes no search or sort for notifications.
      def validate_search(options : Options) : Nil
      end

      def setup(parser : OptionParser, flags : Flags) : Nil
        setup_limit parser, flags
        flags.on parser, "--unread [=BOOL]", "Only the unread notifications (true when passed alone)"
        setup_output parser, flags
      end

      # `--page` is not a notifications flag: the list always reads page one.
      def page_number(options : Options) : Int32
        DEFAULT_PAGE
      end

      def records_for(options : Options) : Array(Record)
        fetch_pages(options) { |page, per_page| notifications_page(options, page, per_page) }
          .map { |json| notification_record(json) }
      end

      # `--unread` reads the active endpoint; the plain list reads the inbox.
      private def notifications_page(options : Options, page : Int32, per_page : Int32) : Page
        return options.client.active_notifications(page, per_page) if unread?(options)

        options.client.notifications(page, per_page)
      end

      private def unread?(options : Options) : Bool
        boolean(options, "unread") || false
      end
    end

    register NotificationsList.new
  end
end
