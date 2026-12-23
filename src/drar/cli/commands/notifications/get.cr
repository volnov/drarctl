require "../../command"
require "./records"

module Drar
  module CLI
    # Shows the useful fields of one received notification.
    class NotificationsGet < Command
      include NotificationRecords

      getter resource : String = "notifications"
      getter action : String = "get"
      getter summary : String = "Get one received notification"
      getter arity : Arity = Arity::One
      getter usage_arguments : String = "<id>"

      def examples : Array(String)
        [
          "drarctl notifications get 42",
        ]
      end

      def run(options : Options, output : IO) : Int32
        id = id_argument(options)
        json = options.client.user_notification(id)
        options.formatter.single output, user_notification_record(Fields.unwrap(json))

        EXIT_SUCCESS
      end
    end

    register NotificationsGet.new
  end
end
