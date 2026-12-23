require "http/server"
require "json"
require "minitest/autorun"
require "socket"
require "uri"

require "../../cli"
require "../test_helper"

# :nodoc:
class CLICommandsDiscussionCommentsTest < Minitest::Test
  include Drar::CLI::TestHelper

  def no_env : Hash(String, String)
    Hash(String, String).new
  end

  # The filters every comment list needs.
  FILTERS = ["--commentable-type=DiscussionThread", "--commentable-id=301"]

  # Asserts *args* fail as a usage error carrying *message*, before calling the API.
  private def assert_usage(args : Array(String), message : String) : Nil
    with_server do |server|
      code, output, error = run_cli(args, api_env(server))

      assert_equal 2, code
      assert_empty output
      assert_includes error, message
      assert_empty server.calls
    end
  end

  # The query parameters of the last call the fake server answered.
  private def last_params(server : Drar::Fake::Server) : URI::Params
    URI::Params.parse(server.calls.last.query || "")
  end

  # An in-process server answering every request with *body* and *status*, for
  # response shapes the fake discussion endpoint cannot produce.
  private def with_json_stub(body : String, status : HTTP::Status = HTTP::Status::OK, &)
    server = HTTP::Server.new do |context|
      context.response.status = status
      context.response.content_type = "application/json"
      context.response.print body
    end
    address = server.bind_tcp("127.0.0.1", 0)
    spawn { server.listen unless server.closed? }

    begin
      yield "http://#{address.address}:#{address.port}"
    ensure
      server.close
    end
  end

  def test_list_writes_one_aligned_row_per_comment
    with_server do |server|
      code, output, error = run_cli(["discussion-comments", "list"] + FILTERS, api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 1 of 1 discussion-comments", output.lines.first
      assert_includes output, "ID"
      assert_includes output, "COMMENTABLE_TYPE"
      assert_includes output, "501"
      assert_includes output, "maker-two"
    end
  end

  def test_list_in_json_is_an_array_of_comment_objects
    with_server do |server|
      code, output, error = run_cli(["discussion-comments", "list", "--format=json"] + FILTERS, api_env(server))
      parsed = JSON.parse(output).as_a

      assert_equal 0, code
      assert_empty error
      assert_equal 1, parsed.size
      assert_equal %w[id commentable_type commentable_id author rating likes_count dislikes_count pinned public replies_count created_at], parsed[0].as_h.keys
      assert_equal "501", parsed[0]["id"].as_s
      assert_equal "DiscussionThread", parsed[0]["commentable_type"].as_s
      assert_equal "301", parsed[0]["commentable_id"].as_s
      assert_equal "maker-two", parsed[0]["author"].as_s
      assert_equal "5", parsed[0]["rating"].as_s
      assert_equal "4", parsed[0]["likes_count"].as_s
      assert_equal "false", parsed[0]["pinned"].as_s
      assert_equal "true", parsed[0]["public"].as_s
      assert_equal "0", parsed[0]["replies_count"].as_s
    end
  end

  def test_list_in_markdown_is_a_table
    with_server do |server|
      code, output, error = run_cli(["discussion-comments", "list", "--format=markdown"] + FILTERS, api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "| id "
      assert_includes output, "| commentable_type"
      assert_includes output, "| 501 "
      assert_includes output, "---:"
    end
  end

  def test_an_empty_list_says_no_records_in_text_and_is_empty_json_and_markdown
    with_server do |server|
      server.discussion_comment_records.clear

      code, output, error = run_cli(["discussion-comments", "list"] + FILTERS, api_env(server))

      assert_equal 0, code
      assert_equal "Showing 0 of 0 discussion-comments\nNo records.\n", output
      assert_empty error

      code, output, error = run_cli(["discussion-comments", "list", "--format=json"] + FILTERS, api_env(server))

      assert_equal 0, code
      assert_equal "[]\n", output
      assert_empty error

      code, output, error = run_cli(["discussion-comments", "list", "--format=markdown"] + FILTERS, api_env(server))

      assert_equal 0, code
      assert_equal "", output
      assert_empty error
    end
  end

  def test_list_asks_for_the_page_and_limit_it_was_given
    with_server do |server|
      code, _output, error = run_cli(
        ["discussion-comments", "list", "--page=2", "--limit=1"] + FILTERS,
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      params = last_params(server)
      assert_equal "2", params["page"]
      assert_equal "1", params["per_page"]
    end
  end

  def test_list_requires_commentable_type_and_id_before_the_api_call
    assert_usage(["discussion-comments", "list"], "discussion-comments list needs --commentable-type")
    assert_usage(["discussion-comments", "list", "--commentable-type=DiscussionThread"], "discussion-comments list needs --commentable-id")
    assert_usage(["discussion-comments", "list", "--commentable-id=301"], "discussion-comments list needs --commentable-type")
  end

  def test_list_rejects_an_unknown_commentable_type
    assert_usage(
      ["discussion-comments", "list", "--commentable-type=Bogus", "--commentable-id=301"],
      "--commentable-type must be one of DiscussionThread, DiscussionAnswer, Product, Printer",
    )
  end

  def test_list_rejects_empty_filter_values
    assert_usage(["discussion-comments", "list", "--commentable-type="], "--commentable-type needs a value")
    assert_usage(["discussion-comments", "list", "--commentable-type=Product", "--commentable-id="], "--commentable-id needs a value")
  end

  def test_list_sends_the_filters_and_sort_as_query_parameters
    {"--sort=-created_at" => "-created_at", "--sort=created_at,-id" => "created_at,-id"}.each do |flag, expected|
      with_server do |server|
        code, _output, error = run_cli(
          ["discussion-comments", "list", "--commentable-type=Product", "--commentable-id=P12345", flag],
          api_env(server),
        )

        assert_equal 0, code, flag
        assert_empty error, flag
        assert_equal Drar::Client::DISCUSSION_COMMENTS_PATH, server.calls.last.path
        params = last_params(server)
        assert_equal "Product", params["commentable_type"]
        assert_equal "P12345", params["commentable_id"]
        assert_equal expected, params["sort"], flag
      end
    end
  end

  def test_get_writes_every_field_of_one_comment
    with_server do |server|
      code, output, error = run_cli(["discussion-comments", "get", "501"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "Same here."
      assert_includes output, "maker-two"
      assert_includes output, "replies_count"
      assert_includes output, "commentable_type"
      assert_equal "#{Drar::Client::DISCUSSION_COMMENTS_PATH}/501", server.calls.last.path

      code, output, error = run_cli(["discussion-comments", "get", "501", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert_equal %w[id commentable_type commentable_id content author is_curator_answer rating pros cons pinned public likes_count dislikes_count replies_count created_at updated_at], parsed.as_h.keys
      assert_equal "501", parsed["id"].as_s
      assert_equal "DiscussionThread", parsed["commentable_type"].as_s
      assert_equal "301", parsed["commentable_id"].as_s
      assert_equal "Fast", parsed["pros"].as_s
      assert_equal "true", parsed["public"].as_s
      assert_equal "0", parsed["replies_count"].as_s
      assert_nil parsed["is_curator_answer"].as_s?
    end
  end

  def test_get_of_an_unknown_comment_is_a_failure
    with_server do |server|
      code, output, error = run_cli(["discussion-comments", "get", "999"], api_env(server))

      assert_equal 1, code
      assert_empty output
      assert_match "unknown record", error
    end
  end

  def test_get_needs_one_argument
    code, output, error = run_cli(["discussion-comments", "get"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match "discussion-comments get needs one argument", error

    code, output, error = run_cli(["discussion-comments", "get", "1", "2"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match "discussion-comments get takes one argument", error
  end

  def test_create_sends_a_post_with_typed_fields
    with_server do |server|
      code, output, error = run_cli(
        [
          "discussion-comments", "create",
          "--commentable-type=DiscussionThread",
          "--commentable-id=301",
          "--content=Same here.",
          "--parent-comment-id=500",
          "--rating=5",
          "--pros=Durable",
          "--cons=Heavy",
          "--public=false",
        ],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_match /id\s+502/, output

      call = server.calls.last
      assert_equal "POST", call.method
      assert_equal Drar::Client::DISCUSSION_COMMENTS_PATH, call.path

      body = JSON.parse(call.body.not_nil!)
      assert_equal %w[commentable_id commentable_type cons content parent_comment_id pros public rating], body.as_h.keys.sort!
      assert_equal "DiscussionThread", body["commentable_type"].as_s
      assert_equal 301, body["commentable_id"].as_i
      assert_equal "Same here.", body["content"].as_s
      assert_equal 500, body["parent_comment_id"].as_i
      assert_equal 5, body["rating"].as_i
      assert_equal "Durable", body["pros"].as_s
      assert_equal "Heavy", body["cons"].as_s
      assert_equal false, body["public"].as_bool
    end
  end

  def test_create_omits_the_optional_fields_that_were_not_passed
    with_server do |server|
      code, _output, error = run_cli(
        ["discussion-comments", "create", "--commentable-type=Product", "--commentable-id=P12345", "--content=Great quality"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      body = JSON.parse(server.calls.last.body.not_nil!)

      assert_equal %w[commentable_id commentable_type content], body.as_h.keys.sort!
      assert_equal "P12345", body["commentable_id"].as_s
      ["parent_comment_id", "rating", "pros", "cons", "public"].each do |field|
        refute body.as_h.has_key?(field)
      end
    end
  end

  def test_create_maps_snake_case_api_fields_to_kebab_case_flags
    body = <<-JSON
      {"success":false,"error":{"fields":{"commentable_type":["is missing"],"parent_comment_id":["is missing"],"content":["is missing"]}}}
      JSON
    args = [
      "discussion-comments", "create",
      "--commentable-type=DiscussionThread",
      "--commentable-id=301",
      "--content=Same here.",
      "--parent-comment-id=500",
    ]
    with_json_stub(body, HTTP::Status::UNPROCESSABLE_ENTITY) do |url|
      env = {"DRAR_API_URL" => url, "DRAR_ACCESS_TOKEN" => "some-token"}
      code, output, error = run_cli(args, env)

      assert_equal 1, code
      assert_empty output
      assert_equal(
        "drarctl: discussion-comments create: the server rejected these values\n" \
        "* --commentable-type=DiscussionThread: is missing\n" \
        "* --parent-comment-id=500: is missing\n" \
        "* --content=Same here.: is missing\n",
        error,
      )
    end
  end

  def test_create_public_alone_is_true
    with_server do |server|
      code, _output, error = run_cli(
        ["discussion-comments", "create", "--commentable-type=Product", "--commentable-id=P12345", "--content=Great quality", "--public"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      body = JSON.parse(server.calls.last.body.not_nil!)
      assert_equal true, body["public"].as_bool
    end
  end

  def test_create_requires_its_flags_before_the_api_call
    assert_usage(
      ["discussion-comments", "create", "--commentable-id=301", "--content=Same here."],
      "discussion-comments create needs --commentable-type",
    )
    assert_usage(
      ["discussion-comments", "create", "--commentable-type=DiscussionThread", "--content=Same here."],
      "discussion-comments create needs --commentable-id",
    )
    assert_usage(
      ["discussion-comments", "create", "--commentable-type=DiscussionThread", "--commentable-id=301"],
      "discussion-comments create needs --content",
    )
  end

  def test_create_reports_every_missing_required_flag_at_once
    assert_usage(
      ["discussion-comments", "create"],
      "discussion-comments create needs --commentable-type, --commentable-id, --content",
    )
  end

  def test_create_rejects_an_unknown_commentable_type
    assert_usage(
      ["discussion-comments", "create", "--commentable-type=Bogus", "--commentable-id=301", "--content=Same here."],
      "--commentable-type must be one of DiscussionThread, DiscussionAnswer, Product, Printer",
    )
  end

  def test_create_rejects_empty_values_before_the_api_call
    assert_usage(
      ["discussion-comments", "create", "--commentable-type=DiscussionThread", "--commentable-id=301", "--content="],
      "--content needs a value",
    )
    assert_usage(
      ["discussion-comments", "create", "--commentable-type=DiscussionThread", "--commentable-id=301", "--content=Same here.", "--pros="],
      "--pros needs a value",
    )
  end

  def test_create_rejects_a_bad_rating_or_public_value
    base = ["discussion-comments", "create", "--commentable-type=Product", "--commentable-id=P12345", "--content=Review"]

    assert_usage(base + ["--rating=0"], "--rating needs a positive number")
    assert_usage(base + ["--rating=abc"], "--rating needs a positive number")
    assert_usage(base + ["--rating=6"], "--rating must be between 1 and 5")
    assert_usage(base + ["--public=maybe"], "--public must be true or false")
  end

  def test_update_sends_a_put_with_the_content
    with_server do |server|
      code, output, error = run_cli(
        ["discussion-comments", "update", "501", "--content=Same here, after the update."],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_match /id\s+501/, output

      call = server.calls.last
      assert_equal "PUT", call.method
      assert_equal "#{Drar::Client::DISCUSSION_COMMENTS_PATH}/501", call.path

      body = JSON.parse(call.body.not_nil!)
      assert_equal ["content"], body.as_h.keys
      assert_equal "Same here, after the update.", body["content"].as_s
    end
  end

  def test_update_requires_content_before_the_api_call
    assert_usage(["discussion-comments", "update", "501"], "discussion-comments update needs --content")
    assert_usage(["discussion-comments", "update", "501", "--content="], "--content needs a value")
  end

  def test_delete_sends_a_delete_and_prints_the_id
    with_server do |server|
      code, output, error = run_cli(["discussion-comments", "delete", "501"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_match /id\s+501/, output

      call = server.calls.last
      assert_equal "DELETE", call.method
      assert_equal "#{Drar::Client::DISCUSSION_COMMENTS_PATH}/501", call.path
      assert_empty server.discussion_comment_records
    end
  end

  def test_like_and_dislike_send_a_put_to_the_vote_paths_and_print_the_id
    with_server do |server|
      {"like", "dislike"}.each do |action|
        code, output, error = run_cli(["discussion-comments", action, "501"], api_env(server))

        assert_equal 0, code
        assert_empty error
        assert_match /id\s+501/, output

        call = server.calls.last
        assert_equal "PUT", call.method
        assert_equal "#{Drar::Client::DISCUSSION_COMMENTS_PATH}/501/#{action}", call.path
      end
    end
  end

  def test_list_and_create_help_show_commentable_id_as_id_or_code
    %w[list create].each do |action|
      code, output, error = run_cli(["discussion-comments", action, "--help"], no_env)

      assert_equal 0, code, action
      assert_empty error, action
      assert_includes output, "--commentable-id=ID|CODE", action
    end
  end

  def test_commentable_id_accepts_a_number_and_a_product_code
    with_server do |server|
      code, _output, error = run_cli(
        ["discussion-comments", "list", "--commentable-type=Product", "--commentable-id=P12345"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal "P12345", last_params(server)["commentable_id"]
    end

    with_server do |server|
      code, _output, error = run_cli(
        ["discussion-comments", "create", "--commentable-type=Product", "--commentable-id=301", "--content=Great quality"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal Drar::Client::DISCUSSION_COMMENTS_PATH, server.calls.last.path
    end
  end

  def test_the_resource_help_lists_the_actions
    code, output, error = run_cli(["discussion-comments", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "USAGE"
    assert_includes output, "drarctl discussion-comments <command> [flags]"
    %w[list get create update delete like dislike].each do |action|
      assert_includes output, "#{action}:"
    end
  end

  def test_client_discussion_comments_returns_a_page_of_comments
    Drar::Fake::Server.run do |server|
      page = server.client.discussion_comments

      assert_equal 1, page.page
      assert_equal 1, page.records.size
      assert_equal 1, page.total_count
      assert_equal 1, page.total_pages
      assert_equal 501, page.records.first["id"].as_i
      assert_equal "Same here.", page.records.first["content"].as_s
      assert_equal Drar::Client::DISCUSSION_COMMENTS_PATH, server.calls.last.path
      assert_equal "page=1&per_page=30", server.calls.last.query
    end
  end

  def test_client_discussion_comments_sends_page_per_page_filters_and_sort
    Drar::Fake::Server.run do |server|
      page = server.client.discussion_comments(
        page: 1,
        per_page: 1,
        filters: {"commentable_type" => "DiscussionThread", "commentable_id" => "301", "sort" => "-created_at"},
      )

      assert_equal 1, page.page
      assert_equal 1, page.records.size
      assert_equal 1, page.total_count
      assert_equal 1, page.total_pages

      params = URI::Params.parse(server.calls.last.query || "")
      assert_equal "1", params["page"]
      assert_equal "1", params["per_page"]
      assert_equal "DiscussionThread", params["commentable_type"]
      assert_equal "301", params["commentable_id"]
      assert_equal "-created_at", params["sort"]
    end
  end

  def test_client_discussion_comment_returns_one_comment
    Drar::Fake::Server.run do |server|
      json = server.client.discussion_comment(501)

      assert_equal 501, json["id"].as_i
      assert_equal "Same here.", json["content"].as_s
      assert_equal Drar::Client::DISCUSSION_COMMENTS_PATH + "/501", server.calls.last.path
    end
  end

  def test_client_create_discussion_comment_returns_the_new_id
    Drar::Fake::Server.run do |server|
      created = server.client.create_discussion_comment({
        "commentable_type" => "DiscussionThread",
        "commentable_id"   => "301",
        "content"          => "A new comment",
        "rating"           => 4,
      })

      assert_equal 502, created["id"].as_i
      assert_equal "POST", server.calls.last.method
      assert_equal Drar::Client::DISCUSSION_COMMENTS_PATH, server.calls.last.path
      record = server.discussion_comment_records.last
      assert_equal "A new comment", record["content"].as_s
      assert_equal 301, record["commentable_id"].as_i
      assert_equal 4, record["rating"].as_i
    end
  end

  def test_client_update_discussion_comment_puts_the_fields
    Drar::Fake::Server.run do |server|
      response = server.client.update_discussion_comment(501, {"content" => "Changed"})

      assert response["success"].as_bool
      assert_equal "PUT", server.calls.last.method
      assert_equal Drar::Client::DISCUSSION_COMMENTS_PATH + "/501", server.calls.last.path
      assert_equal %({"content":"Changed"}), server.calls.last.body
      record = server.discussion_comment_records.find { |entry| entry["id"].as_i == 501 }.not_nil!
      assert_equal "Changed", record["content"].as_s
    end
  end

  def test_client_delete_discussion_comment_deletes_the_record
    Drar::Fake::Server.run do |server|
      response = server.client.delete_discussion_comment(501)

      assert response["success"].as_bool
      assert_equal "DELETE", server.calls.last.method
      assert_equal Drar::Client::DISCUSSION_COMMENTS_PATH + "/501", server.calls.last.path
      assert_empty server.discussion_comment_records
    end
  end

  def test_client_like_and_dislike_discussion_comment_vote
    Drar::Fake::Server.run do |server|
      response = server.client.like_discussion_comment(501)

      assert response["success"].as_bool
      assert_equal "PUT", server.calls.last.method
      assert_equal Drar::Client::DISCUSSION_COMMENTS_PATH + "/501/like", server.calls.last.path
      record = server.discussion_comment_records.find { |entry| entry["id"].as_i == 501 }.not_nil!
      assert_equal 5, record["likes_count"].as_i

      response = server.client.dislike_discussion_comment(501)

      assert response["success"].as_bool
      assert_equal Drar::Client::DISCUSSION_COMMENTS_PATH + "/501/dislike", server.calls.last.path
      assert_equal 2, record["dislikes_count"].as_i
    end
  end
end
