require "../discussion_command"

module Drar
  module CLI
    # Shows one discussion thread.
    class DiscussionThreadsGet < DiscussionCommand
      getter resource : String = "discussion-threads"
      getter action : String = "get"
      getter summary : String = "Get one discussion thread"

      def run(options : Options, output : IO) : Int32
        json = Fields.unwrap(options.client.discussion_thread(id(options)))

        options.formatter.single output, record(json)

        EXIT_SUCCESS
      end

      private def record(json : JSON::Any) : Record
        Record{
          "id"                => Fields.value(json, "id"),
          "title"             => Fields.value(json, "title"),
          "content"           => Fields.value(json, "content"),
          "author"            => Fields.value(json, "author", "nickname"),
          "is_curator_answer" => Fields.value(json, "is_curator_answer"),
          "answers_count"     => Fields.value(json, "answers_count"),
          "comments_count"    => Fields.value(json, "comments_count"),
          "likes_count"       => Fields.value(json, "likes_count"),
          "dislikes_count"    => Fields.value(json, "dislikes_count"),
          "created_at"        => Fields.value(json, "created_at"),
          "updated_at"        => Fields.value(json, "updated_at"),
        }
      end
    end

    register DiscussionThreadsGet.new
  end
end
