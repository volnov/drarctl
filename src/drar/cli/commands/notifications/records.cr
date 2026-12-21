module Drar
  module CLI
    # The rows the notification commands print.
    module NotificationRecords
      # One notification as a list row: the fields the inbox shows.
      private def notification_record(json : JSON::Any) : Record
        Record{
          "id"           => Fields.text_field(json, "user_notification_id"),
          "type"         => Fields.text_field(json, "notification_type"),
          "status"       => Fields.text_field(json, "status"),
          "title"        => Fields.text_field(json, "title_uk") || Fields.text_field(json, "title_en"),
          "snooze_until" => Fields.text_field(json, "snooze_until"),
          "created_at"   => Fields.text_field(json, "created_at"),
        }
      end

      # Whether a notification still waits for an answer: unread, and without
      # a poll response, the same two the web app's popup queue keeps.
      private def waiting?(json : JSON::Any) : Bool
        return false unless Fields.text_field(json, "status") == "unread"

        selected = Fields.node(json, "response", "selected_options").try(&.as_a?)
        selected.nil? || selected.empty?
      end
    end
  end
end
