require "../discussion_command"

module Drar
  module CLI
    # Deletes one comment or review.
    class DiscussionCommentsDelete < DiscussionCommand
      getter resource : String = "discussion-comments"
      getter action : String = "delete"
      getter summary : String = "Delete a discussion comment"

      def run(options : Options, output : IO) : Int32
        id = id(options)
        options.client.delete_discussion_comment(id)
        print_id options, output, id

        EXIT_SUCCESS
      end
    end

    register DiscussionCommentsDelete.new
  end
end
