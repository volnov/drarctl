require "../discussion_command"

module Drar
  module CLI
    # Edits a discussion thread's title or content.
    class DiscussionThreadsUpdate < DiscussionCommand
      getter resource : String = "discussion-threads"
      getter action : String = "update"
      getter summary : String = "Update a discussion thread"

      def examples : Array(String)
        [
          %(drarctl discussion-threads update 301 --title="Layer shifting on tall prints"),
          %(drarctl discussion-threads update 301 --content="It happens above 100 mm."),
        ]
      end

      def setup(parser : OptionParser, flags : Flags) : Nil
        flags.on parser, "--title=TITLE", "Thread title (optional; pass --title or --content)"
        flags.on parser, "--content=CONTENT", "Thread content (optional; pass --title or --content)"
      end

      def run(options : Options, output : IO) : Int32
        id = id(options)
        fields = {} of String => String?
        if title = optional_value(options, "title")
          fields["title"] = title
        end
        if content = optional_value(options, "content")
          fields["content"] = content
        end
        raise UsageError.new("discussion-threads update needs at least one field") if fields.empty?

        options.client.update_discussion_thread(id, fields)
        print_id options, output, id

        EXIT_SUCCESS
      end
    end

    register DiscussionThreadsUpdate.new
  end
end
