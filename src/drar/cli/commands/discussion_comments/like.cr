require "../discussion_command"

module Drar
  module CLI
    # Likes one comment or review.
    class DiscussionCommentsLike < DiscussionCommand
      getter resource : String = "discussion-comments"
      getter action : String = "like"
      getter summary : String = "Like a discussion comment"

      def run(options : Options, output : IO) : Int32
        id = id(options)
        options.client.like_discussion_comment(id)
        print_id options, output, id

        EXIT_SUCCESS
      end
    end

    register DiscussionCommentsLike.new
  end
end
