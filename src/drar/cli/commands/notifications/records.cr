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

      # One received notification as a detail record: the inbox fields and
      # the options as their titles.
      private def user_notification_record(json : JSON::Any) : Record
        Record{
          "id"           => Fields.text_field(json, "id"),
          "type"         => notification_type(json),
          "status"       => Fields.text_field(json, "status"),
          "title"        => notification_title(json),
          "options"      => notification_options(json),
          "snooze_until" => Fields.text_field(json, "snooze_until"),
          "created_at"   => Fields.text_field(json, "created_at"),
        }
      end

      private def notification_type(json : JSON::Any) : String?
        Fields.text_value(json, "notification", "type") || Fields.text_field(json, "notification_type")
      end

      private def notification_title(json : JSON::Any) : String?
        Fields.text_value(json, "notification", "title_uk") ||
          Fields.text_value(json, "notification", "title_en") ||
          Fields.text_field(json, "title_uk") ||
          Fields.text_field(json, "title_en")
      end

      private def notification_options(json : JSON::Any) : Array(String)?
        option_titles(Fields.node(json, "options")) ||
          option_titles(Fields.node(json, "notification", "options"))
      end

      private def option_titles(node : JSON::Any?) : Array(String)?
        options = node.try(&.as_a?)
        return unless options

        titles = options.compact_map { |option| Fields.text_field(option, "title") }
        titles.empty? ? nil : titles
      end
    end
  end
end
