require "option_parser"

require "../../list_command"

module Drar
  module CLI
    # Lists the discussion threads of one discussable.
    class DiscussionThreadsList < ListCommand
      getter resource : String = "discussion-threads"
      getter action : String = "list"
      getter summary : String = "List discussion threads for a product, printer or feedback"

      # What a thread can belong to.
      DISCUSSABLE_TYPES = %w[Product Printer Feedback]

      def examples : Array(String)
        [
          "drarctl discussion-threads list --discussable-type=Product --discussable-id=P12345",
          "drarctl discussion-threads list --discussable-type=Printer --discussable-id=7 --limit=10",
        ]
      end

      def web_path(options : Options) : String
        "/platform/discussions"
      end

      # The API filters and sorts these threads, so there is no local search.
      def searchable? : Bool
        false
      end

      # `GET /api/discussion_threads` clamps per_page to 100.
      def max_limit : Int32?
        MAX_PAGE_SIZE
      end

      def validate(options : Options) : Nil
        page_number(options)
        page_size(options)
        discussable_type(options)
        discussable_id(options)
      end

      def setup(parser : OptionParser, flags : Flags) : Nil
        setup_pagination parser, flags
        setup_output parser, flags
        flags.on parser, "--discussable-type=TYPE", "What the thread belongs to: #{DISCUSSABLE_TYPES.join(", ")} (required)"
        flags.on parser, "--discussable-id=ID|CODE", "Discussable id or product code (required)"
        flags.on parser, "--sort=SORT", "Sort order: FIELD or -FIELD, comma separated"
      end

      def records_for(options : Options) : Array(Record)
        filters = {
          "discussable_type" => discussable_type(options),
          "discussable_id"   => discussable_id(options),
        }
        add filters, "sort", sort_order(options)

        records = fetch_pages(options) do |page, per_page|
          options.client.discussion_threads(page, per_page, filters)
        end

        records.map { |json| record(json) }
      end

      private def discussable_type(options : Options) : String
        type = choice(options, "discussable-type", DISCUSSABLE_TYPES)
        raise UsageError.new("discussion-threads list needs --discussable-type") unless type

        type
      end

      private def discussable_id(options : Options) : String
        id = text(options, "discussable-id")
        raise UsageError.new("discussion-threads list needs --discussable-id") unless id

        id
      end

      private def record(json : JSON::Any) : Record
        Record{
          "id"             => Fields.value(json, "id"),
          "title"          => Fields.value(json, "title"),
          "author"         => Fields.value(json, "author", "nickname"),
          "answers_count"  => Fields.value(json, "answers_count"),
          "comments_count" => Fields.value(json, "comments_count"),
          "likes_count"    => Fields.value(json, "likes_count"),
          "dislikes_count" => Fields.value(json, "dislikes_count"),
          "created_at"     => Fields.value(json, "created_at"),
        }
      end
    end

    register DiscussionThreadsList.new
  end
end
