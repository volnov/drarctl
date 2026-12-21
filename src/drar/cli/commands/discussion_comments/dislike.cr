require "../discussion_command"

module Drar
  module CLI
    # Dislikes one comment or review.
    class DiscussionCommentsDislike < DiscussionCommand
      getter resource : String = "discussion-comments"
      getter action : String = "dislike"
      getter summary : String = "Dislike a discussion comment"

      def run(options : Options, output : IO) : Int32
        id = id(options)
        options.client.dislike_discussion_comment(id)
        print_id options, output, id

        EXIT_SUCCESS
      end
    end

    register DiscussionCommentsDislike.new
  end
end
