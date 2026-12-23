require "../discussion_command"

module Drar
  module CLI
    # Creates a discussion thread on a product, printer or feedback.
    class DiscussionThreadsCreate < DiscussionCommand
      getter resource : String = "discussion-threads"
      getter action : String = "create"
      getter summary : String = "Create a discussion thread"

      # What a thread can belong to.
      DISCUSSABLE_TYPES = %w[Product Printer Feedback]

      def arity : Arity
        Arity::None
      end

      def examples : Array(String)
        [
          %(drarctl discussion-threads create --discussable-type=Product --discussable-id=P12345 --title="Layer shifting" --content="The layers shift on tall prints."),
        ]
      end

      def setup(parser : OptionParser, flags : Flags) : Nil
        flags.on parser, "--discussable-type=TYPE", "What the thread belongs to: #{DISCUSSABLE_TYPES.join(", ")} (required)"
        flags.on parser, "--discussable-id=ID|CODE", "Discussable id or product code (required)"
        flags.on parser, "--title=TITLE", "Thread title (required)"
        flags.on parser, "--content=CONTENT", "Thread content (required)"
      end

      def run(options : Options, output : IO) : Int32
        require_flags(options, "discussable-type", "discussable-id", "title", "content")
        fields = {
          "discussable_type" => required_choice(options, "discussable-type", DISCUSSABLE_TYPES),
          "discussable_id"   => required(options, "discussable-id"),
          "title"            => required(options, "title"),
          "content"          => required(options, "content"),
        }

        json = options.client.create_discussion_thread(fields)
        print_id options, output, json["id"]?.try(&.to_s)

        EXIT_SUCCESS
      end
    end

    register DiscussionThreadsCreate.new
  end
end
