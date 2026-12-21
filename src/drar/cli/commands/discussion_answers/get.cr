require "../discussion_command"

module Drar
  module CLI
    # Shows one answer to a discussion thread.
    class DiscussionAnswersGet < DiscussionCommand
      getter resource : String = "discussion-answers"
      getter action : String = "get"
      getter summary : String = "Get one discussion answer"

      def run(options : Options, output : IO) : Int32
        json = Fields.unwrap(options.client.discussion_answer(id(options)))

        options.formatter.single output, record(json)

        EXIT_SUCCESS
      end

      private def record(json : JSON::Any) : Record
        Record{
          "id"                   => Fields.value(json, "id"),
          "discussion_thread_id" => Fields.value(json, "discussion_thread_id"),
          "content"              => Fields.value(json, "content"),
          "correct"              => Fields.value(json, "correct"),
          "author"               => Fields.value(json, "author", "nickname"),
          "is_curator_answer"    => Fields.value(json, "is_curator_answer"),
          "comments_count"       => Fields.value(json, "comments_count"),
          "likes_count"          => Fields.value(json, "likes_count"),
          "dislikes_count"       => Fields.value(json, "dislikes_count"),
          "created_at"           => Fields.value(json, "created_at"),
          "updated_at"           => Fields.value(json, "updated_at"),
        }
      end
    end

    register DiscussionAnswersGet.new
  end
end
