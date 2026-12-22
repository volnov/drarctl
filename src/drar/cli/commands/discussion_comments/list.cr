require "option_parser"

require "../../list_command"

module Drar
  module CLI
    # Lists the comments or reviews of one commentable.
    class DiscussionCommentsList < ListCommand
      getter resource : String = "discussion-comments"
      getter action : String = "list"
      getter summary : String = "List comments and reviews for a thread, answer, product or printer"

      # What a comment can belong to.
      COMMENTABLE_TYPES = %w[DiscussionThread DiscussionAnswer Product Printer]

      def examples : Array(String)
        [
          "drarctl discussion-comments list --commentable-type=DiscussionThread --commentable-id=301",
          "drarctl discussion-comments list --commentable-type=Product --commentable-id=P12345 --limit=10",
        ]
      end

      def web_path(options : Options) : String
        "/platform/discussions"
      end

      # The API filters and sorts these comments, so there is no local search.
      def searchable? : Bool
        false
      end

      # `GET /api/discussion_comments` clamps per_page to 100.
      def max_limit : Int32?
        MAX_PAGE_SIZE
      end

      def validate(options : Options) : Nil
        page_number(options)
        page_size(options)
        commentable_type(options)
        commentable_id(options)
      end

      def setup(parser : OptionParser, flags : Flags) : Nil
        setup_pagination parser, flags
        setup_output parser, flags
        flags.on parser, "--commentable-type=TYPE", "What the comment belongs to: #{COMMENTABLE_TYPES.join(", ")} (required)"
        flags.on parser, "--commentable-id=ID|CODE", "Commentable id or product code (required)"
        flags.on parser, "--sort=SORT", "Sort order: FIELD or -FIELD, comma separated"
      end

      def records_for(options : Options) : Array(Record)
        filters = {
          "commentable_type" => commentable_type(options),
          "commentable_id"   => commentable_id(options),
        }
        add filters, "sort", sort_order(options)

        records = fetch_pages(options) do |page, per_page|
          options.client.discussion_comments(page, per_page, filters)
        end

        records.map { |json| record(json) }
      end

      private def commentable_type(options : Options) : String
        type = choice(options, "commentable-type", COMMENTABLE_TYPES)
        raise UsageError.new("discussion-comments list needs --commentable-type") unless type

        type
      end

      private def commentable_id(options : Options) : String
        id = text(options, "commentable-id")
        raise UsageError.new("discussion-comments list needs --commentable-id") unless id

        id
      end

      private def record(json : JSON::Any) : Record
        Record{
          "id"               => Fields.value(json, "id"),
          "commentable_type" => Fields.value(json, "commentable_type"),
          "commentable_id"   => Fields.value(json, "commentable_id"),
          "author"           => Fields.value(json, "author", "nickname"),
          "rating"           => Fields.value(json, "rating"),
          "likes_count"      => Fields.value(json, "likes_count"),
          "dislikes_count"   => Fields.value(json, "dislikes_count"),
          "pinned"           => Fields.value(json, "pinned"),
          "public"           => Fields.value(json, "public"),
          "replies_count"    => Fields.node(json, "replies").try(&.as_a?).try(&.size).try(&.to_s),
          "created_at"       => Fields.value(json, "created_at"),
        }
      end
    end

    register DiscussionCommentsList.new
  end
end
