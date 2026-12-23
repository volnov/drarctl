require "../discussion_command"

module Drar
  module CLI
    # Writes a comment or review on a thread, answer, product or printer.
    class DiscussionCommentsCreate < DiscussionCommand
      getter resource : String = "discussion-comments"
      getter action : String = "create"
      getter summary : String = "Create a discussion comment"

      # What a comment can belong to.
      COMMENTABLE_TYPES = %w[DiscussionThread DiscussionAnswer Product Printer]

      def arity : Arity
        Arity::None
      end

      def examples : Array(String)
        [
          %(drarctl discussion-comments create --commentable-type=DiscussionThread --commentable-id=301 --content="Same here."),
          %(drarctl discussion-comments create --commentable-type=Product --commentable-id=P12345 --content="Great quality" --rating=5 --pros="Durable" --cons="Heavy"),
        ]
      end

      def setup(parser : OptionParser, flags : Flags) : Nil
        flags.on parser, "--commentable-type=TYPE", "What the comment belongs to: #{COMMENTABLE_TYPES.join(", ")} (required)"
        flags.on parser, "--commentable-id=ID|CODE", "Commentable id or product code (required)"
        flags.on parser, "--content=CONTENT", "Comment content (required)"
        flags.on parser, "--parent-comment-id=ID", "Parent comment id for a reply"
        flags.on parser, "--rating=N", "Review rating (1 - 5)"
        flags.on parser, "--pros=TEXT", "Review advantages"
        flags.on parser, "--cons=TEXT", "Review disadvantages"
        flags.on parser, "--public [=BOOL]", "Whether the comment is public (true when passed alone)"
      end

      def run(options : Options, output : IO) : Int32
        require_flags(options, "commentable-type", "commentable-id", "content")
        fields = {} of String => String | Int64 | Bool
        fields["commentable_type"] = required_choice(options, "commentable-type", COMMENTABLE_TYPES)
        fields["commentable_id"] = required(options, "commentable-id")
        fields["content"] = required(options, "content")

        if parent = positive(options, "parent-comment-id")
          fields["parent_comment_id"] = parent
        end
        if score = rating(options)
          fields["rating"] = score
        end
        if pros = optional_value(options, "pros")
          fields["pros"] = pros
        end
        if cons = optional_value(options, "cons")
          fields["cons"] = cons
        end
        public_flag = boolean(options, "public")
        fields["public"] = public_flag unless public_flag.nil?

        json = options.client.create_discussion_comment(fields)
        print_id options, output, json["id"]?.try(&.to_s)

        EXIT_SUCCESS
      end

      # The rating flag, a number from 1 to 5.
      private def rating(options : Options) : Int64?
        number = positive(options, "rating")
        return number if number.nil? || number <= 5

        raise UsageError.new("--rating must be between 1 and 5")
      end
    end

    register DiscussionCommentsCreate.new
  end
end
