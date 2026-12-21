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
          "drarctl notifications list --limit=10",
        ]
      end

      def web_path(options : Options) : String
        "/notifications"
      end

      def validate(options : Options) : Nil
        page_number(options)
        page_size(options)
      end

      # The API takes no search or sort for notifications.
      def validate_search(options : Options) : Nil
      end

      def setup(parser : OptionParser, flags : Flags) : Nil
        flags.on parser, "--limit=N", "Number of records to fetch (default 30; max #{MAX_PAGE_SIZE} per page, larger limits paginate)"
        setup_output parser, flags
      end

      # `--page` is not a notifications flag: the list always reads page one.
      def page_number(options : Options) : Int32
        DEFAULT_PAGE
      end

      def records_for(options : Options) : Array(Record)
        records = fetch_pages(options) { |page, per_page| options.client.notifications(page, per_page) }
        records.select { |json| waiting?(json) }.map { |json| notification_record(json) }
      end
    end

    register NotificationsList.new
  end
end
