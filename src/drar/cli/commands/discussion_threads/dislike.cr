require "../discussion_command"

module Drar
  module CLI
    # Dislikes one discussion thread.
    class DiscussionThreadsDislike < DiscussionCommand
      getter resource : String = "discussion-threads"
      getter action : String = "dislike"
      getter summary : String = "Dislike a discussion thread"

      def run(options : Options, output : IO) : Int32
        id = id(options)
        options.client.dislike_discussion_thread(id)
        print_id options, output, id

        EXIT_SUCCESS
      end
    end

    register DiscussionThreadsDislike.new
  end
end
