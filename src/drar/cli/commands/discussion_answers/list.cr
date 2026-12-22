require "option_parser"

require "../../list_command"

module Drar
  module CLI
    # Lists the answers to one discussion thread.
    class DiscussionAnswersList < ListCommand
      getter resource : String = "discussion-answers"
      getter action : String = "list"
      getter summary : String = "List the answers to a discussion thread"

      def examples : Array(String)
        [
          "drarctl discussion-answers list --discussion-thread-id=301",
        ]
      end

      def web_path(options : Options) : String
        "/platform/discussions"
      end

      # The API filters and sorts these answers, so there is no local search.
      def searchable? : Bool
        false
      end

      # `GET /api/discussion_answers` clamps per_page to 100.
      def max_limit : Int32?
        MAX_PAGE_SIZE
      end

      def validate(options : Options) : Nil
        page_number(options)
        page_size(options)
        discussion_thread_id(options)
      end

      def setup(parser : OptionParser, flags : Flags) : Nil
        setup_pagination parser, flags
        setup_output parser, flags
        flags.on parser, "--discussion-thread-id=ID", "Discussion thread id (required)"
        flags.on parser, "--sort=SORT", "Sort order: FIELD or -FIELD, comma separated"
      end

      def records_for(options : Options) : Array(Record)
        filters = {"discussion_thread_id" => discussion_thread_id(options).to_s}
        add filters, "sort", sort_order(options)

        records = fetch_pages(options) do |page, per_page|
          options.client.discussion_answers(page, per_page, filters)
        end

        records.map { |json| record(json) }
      end

      private def discussion_thread_id(options : Options) : Int32
        id = optional_positive(options, "discussion-thread-id")
        raise UsageError.new("discussion-answers list needs --discussion-thread-id") unless id

        id
      end

      private def record(json : JSON::Any) : Record
        Record{
          "id"                   => Fields.value(json, "id"),
          "discussion_thread_id" => Fields.value(json, "discussion_thread_id"),
          "correct"              => Fields.value(json, "correct"),
          "author"               => Fields.value(json, "author", "nickname"),
          "comments_count"       => Fields.value(json, "comments_count"),
          "likes_count"          => Fields.value(json, "likes_count"),
          "dislikes_count"       => Fields.value(json, "dislikes_count"),
          "created_at"           => Fields.value(json, "created_at"),
        }
      end
    end

    register DiscussionAnswersList.new
  end
end
