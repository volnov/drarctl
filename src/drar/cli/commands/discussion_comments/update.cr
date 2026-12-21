require "../discussion_command"

module Drar
  module CLI
    # Edits one comment or review.
    class DiscussionCommentsUpdate < DiscussionCommand
      getter resource : String = "discussion-comments"
      getter action : String = "update"
      getter summary : String = "Update a discussion comment"

      def examples : Array(String)
        [
          %(drarctl discussion-comments update 501 --content="Same here, after the update."),
        ]
      end

      def setup(parser : OptionParser, flags : Flags) : Nil
        flags.on parser, "--content=CONTENT", "Comment content (required)"
      end

      def run(options : Options, output : IO) : Int32
        id = id(options)
        fields = {"content" => required(options, "content")}

        options.client.update_discussion_comment(id, fields)
        print_id options, output, id

        EXIT_SUCCESS
      end
    end

    register DiscussionCommentsUpdate.new
  end
end
