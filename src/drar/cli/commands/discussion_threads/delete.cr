require "../discussion_command"

module Drar
  module CLI
    # Deletes one discussion thread.
    class DiscussionThreadsDelete < DiscussionCommand
      getter resource : String = "discussion-threads"
      getter action : String = "delete"
      getter summary : String = "Delete a discussion thread"

      def run(options : Options, output : IO) : Int32
        id = id(options)
        options.client.delete_discussion_thread(id)
        print_id options, output, id

        EXIT_SUCCESS
      end
    end

    register DiscussionThreadsDelete.new
  end
end
