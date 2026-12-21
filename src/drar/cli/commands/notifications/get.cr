require "../../command"

module Drar
  module CLI
    # Shows every field of one received notification.
    class NotificationsGet < Command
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
        record = Fields.record(Fields.unwrap(json))
        options.formatter.single output, record

        EXIT_SUCCESS
      end
    end

    register NotificationsGet.new
  end
end
