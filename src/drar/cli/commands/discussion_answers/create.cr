require "../discussion_command"

module Drar
  module CLI
    # Answers a discussion thread.
    class DiscussionAnswersCreate < DiscussionCommand
      getter resource : String = "discussion-answers"
      getter action : String = "create"
      getter summary : String = "Create a discussion answer"

      def arity : Arity
        Arity::None
      end

      def examples : Array(String)
        [
          %(drarctl discussion-answers create --discussion-thread-id=301 --content="Tighten the belts."),
        ]
      end

      def setup(parser : OptionParser, flags : Flags) : Nil
        flags.on parser, "--discussion-thread-id=ID", "Discussion thread id (required)"
        flags.on parser, "--content=CONTENT", "Answer content (required)"
      end

      def run(options : Options, output : IO) : Int32
        require_flags(options, "discussion-thread-id", "content")
        fields = {
          "discussion_thread_id" => required_positive(options, "discussion-thread-id").to_s,
          "content"              => required(options, "content"),
        }

        json = options.client.create_discussion_answer(fields)
        print_id options, output, json["id"]?.try(&.to_s)

        EXIT_SUCCESS
      end
    end

    register DiscussionAnswersCreate.new
  end
end
