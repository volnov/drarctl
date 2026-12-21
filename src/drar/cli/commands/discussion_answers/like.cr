require "../discussion_command"

module Drar
  module CLI
    # Likes one answer to a discussion thread.
    class DiscussionAnswersLike < DiscussionCommand
      getter resource : String = "discussion-answers"
      getter action : String = "like"
      getter summary : String = "Like a discussion answer"

      def run(options : Options, output : IO) : Int32
        id = id(options)
        options.client.like_discussion_answer(id)
        print_id options, output, id

        EXIT_SUCCESS
      end
    end

    register DiscussionAnswersLike.new
  end
end
