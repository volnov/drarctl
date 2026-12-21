require "../discussion_command"

module Drar
  module CLI
    # Deletes one answer to a discussion thread.
    class DiscussionAnswersDelete < DiscussionCommand
      getter resource : String = "discussion-answers"
      getter action : String = "delete"
      getter summary : String = "Delete a discussion answer"

      def run(options : Options, output : IO) : Int32
        id = id(options)
        options.client.delete_discussion_answer(id)
        print_id options, output, id

        EXIT_SUCCESS
      end
    end

    register DiscussionAnswersDelete.new
  end
end
