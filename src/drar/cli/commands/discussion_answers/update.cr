require "../discussion_command"

module Drar
  module CLI
    # Edits one answer to a discussion thread.
    class DiscussionAnswersUpdate < DiscussionCommand
      getter resource : String = "discussion-answers"
      getter action : String = "update"
      getter summary : String = "Update a discussion answer"

      def examples : Array(String)
        [
          %(drarctl discussion-answers update 401 --content="Tighten the belts and the screws."),
        ]
      end

      def setup(parser : OptionParser, flags : Flags) : Nil
        flags.on parser, "--content=CONTENT", "Answer content (required)"
      end

      def run(options : Options, output : IO) : Int32
        id = id(options)
        fields = {"content" => required(options, "content")}

        options.client.update_discussion_answer(id, fields)
        print_id options, output, id

        EXIT_SUCCESS
      end
    end

    register DiscussionAnswersUpdate.new
  end
end
