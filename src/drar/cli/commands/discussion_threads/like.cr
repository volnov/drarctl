require "../discussion_command"

module Drar
  module CLI
    # Likes one discussion thread.
    class DiscussionThreadsLike < DiscussionCommand
      getter resource : String = "discussion-threads"
      getter action : String = "like"
      getter summary : String = "Like a discussion thread"

      def run(options : Options, output : IO) : Int32
        id = id(options)
        options.client.like_discussion_thread(id)
        print_id options, output, id

        EXIT_SUCCESS
      end
    end

    register DiscussionThreadsLike.new
  end
end
