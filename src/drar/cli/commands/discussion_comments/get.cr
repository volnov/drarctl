require "../discussion_command"

module Drar
  module CLI
    # Shows one comment or review.
    class DiscussionCommentsGet < DiscussionCommand
      getter resource : String = "discussion-comments"
      getter action : String = "get"
      getter summary : String = "Get one discussion comment"

      def run(options : Options, output : IO) : Int32
        json = Fields.unwrap(options.client.discussion_comment(id(options)))

        options.formatter.single output, record(json)

        EXIT_SUCCESS
      end

      private def record(json : JSON::Any) : Record
        Record{
          "id"                => Fields.value(json, "id"),
          "commentable_type"  => Fields.value(json, "commentable_type"),
          "commentable_id"    => Fields.value(json, "commentable_id"),
          "content"           => Fields.value(json, "content"),
          "author"            => Fields.value(json, "author", "nickname"),
          "is_curator_answer" => Fields.value(json, "is_curator_answer"),
          "rating"            => Fields.value(json, "rating"),
          "pros"              => Fields.value(json, "pros"),
          "cons"              => Fields.value(json, "cons"),
          "pinned"            => Fields.value(json, "pinned"),
          "public"            => Fields.value(json, "public"),
          "likes_count"       => Fields.value(json, "likes_count"),
          "dislikes_count"    => Fields.value(json, "dislikes_count"),
          "replies_count"     => Fields.node(json, "replies").try(&.as_a?).try(&.size).try(&.to_s),
          "created_at"        => Fields.value(json, "created_at"),
          "updated_at"        => Fields.value(json, "updated_at"),
        }
      end
    end

    register DiscussionCommentsGet.new
  end
end
