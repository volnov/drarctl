require "../../command"

module Drar
  module CLI
    # Marks one received notification read.
    class NotificationsRead < Command
      getter resource : String = "notifications"
      getter action : String = "read"
      getter summary : String = "Mark one notification read"
      getter arity : Arity = Arity::One
      getter usage_arguments : String = "<id>"

      def examples : Array(String)
        [
          "drarctl notifications read 42",
        ]
      end

      def run(options : Options, output : IO) : Int32
        id = id_argument(options)
        options.client.read_user_notification(id)
        record = Record{
          "user_notification_id" => id,
          "status"               => "read",
        }
        options.formatter.single output, record

        EXIT_SUCCESS
      end
    end

    register NotificationsRead.new
  end
end
