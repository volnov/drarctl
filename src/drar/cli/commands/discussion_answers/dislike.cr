require "../discussion_command"

module Drar
  module CLI
    # Dislikes one answer to a discussion thread.
    class DiscussionAnswersDislike < DiscussionCommand
      getter resource : String = "discussion-answers"
      getter action : String = "dislike"
      getter summary : String = "Dislike a discussion answer"

      def run(options : Options, output : IO) : Int32
        id = id(options)
        options.client.dislike_discussion_answer(id)
        print_id options, output, id

        EXIT_SUCCESS
      end
    end

    register DiscussionAnswersDislike.new
  end
end
