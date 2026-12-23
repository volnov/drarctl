require "json"
require "minitest/autorun"
require "uri"

require "../../cli"
require "../test_helper"

# :nodoc:
class CLICommandsDiscussionAnswersTest < Minitest::Test
  include Drar::CLI::TestHelper

  def no_env : Hash(String, String)
    Hash(String, String).new
  end

  # The filter every answer list needs.
  FILTERS = ["--discussion-thread-id=301"]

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

  def test_list_writes_one_aligned_row_per_answer
    with_server do |server|
      code, output, error = run_cli(["discussion-answers", "list"] + FILTERS, api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 1 of 1 discussion-answers", output.lines.first
      assert_includes output, "ID"
      assert_includes output, "DISCUSSION_THREAD_ID"
      assert_includes output, "401"
      assert_includes output, "maker-one"
    end
  end

  def test_list_in_json_is_an_array_of_answer_objects
    with_server do |server|
      code, output, error = run_cli(["discussion-answers", "list", "--format=json"] + FILTERS, api_env(server))
      parsed = JSON.parse(output).as_a

      assert_equal 0, code
      assert_empty error
      assert_equal 1, parsed.size
      assert_equal %w[id discussion_thread_id correct author comments_count likes_count dislikes_count created_at], parsed[0].as_h.keys
      assert_equal "401", parsed[0]["id"].as_s
      assert_equal "301", parsed[0]["discussion_thread_id"].as_s
      assert_equal "true", parsed[0]["correct"].as_s
      assert_equal "maker-one", parsed[0]["author"].as_s
      assert_equal "2", parsed[0]["likes_count"].as_s
    end
  end

  def test_list_in_markdown_is_a_table
    with_server do |server|
      code, output, error = run_cli(["discussion-answers", "list", "--format=markdown"] + FILTERS, api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "| id "
      assert_includes output, "| discussion_thread_id"
      assert_includes output, "| 401 "
      assert_includes output, "---:"
    end
  end

  def test_an_empty_list_says_no_records_in_text_and_is_empty_json_and_markdown
    with_server do |server|
      server.discussion_answer_records.clear

      code, output, error = run_cli(["discussion-answers", "list"] + FILTERS, api_env(server))

      assert_equal 0, code
      assert_equal "Showing 0 of 0 discussion-answers\nNo records.\n", output
      assert_empty error

      code, output, error = run_cli(["discussion-answers", "list", "--format=json"] + FILTERS, api_env(server))

      assert_equal 0, code
      assert_equal "[]\n", output
      assert_empty error

      code, output, error = run_cli(["discussion-answers", "list", "--format=markdown"] + FILTERS, api_env(server))

      assert_equal 0, code
      assert_equal "", output
      assert_empty error
    end
  end

  def test_list_asks_for_the_page_and_limit_it_was_given
    with_server do |server|
      code, _output, error = run_cli(
        ["discussion-answers", "list", "--page=2", "--limit=1"] + FILTERS,
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      params = last_params(server)
      assert_equal "2", params["page"]
      assert_equal "1", params["per_page"]
    end
  end

  def test_list_requires_a_discussion_thread_id_before_the_api_call
    assert_usage(["discussion-answers", "list"], "discussion-answers list needs --discussion-thread-id")
  end

  def test_list_rejects_an_empty_or_invalid_discussion_thread_id
    assert_usage(["discussion-answers", "list", "--discussion-thread-id="], "--discussion-thread-id needs a value")
    ["0", "-1", "abc"].each do |value|
      assert_usage(["discussion-answers", "list", "--discussion-thread-id=#{value}"], "--discussion-thread-id needs a positive number")
    end
  end

  def test_list_sends_the_filter_and_sort_as_query_parameters
    {"--sort=-created_at" => "-created_at", "--sort=created_at,-id" => "created_at,-id"}.each do |flag, expected|
      with_server do |server|
        code, _output, error = run_cli(
          ["discussion-answers", "list", "--discussion-thread-id=301", flag],
          api_env(server),
        )

        assert_equal 0, code, flag
        assert_empty error, flag
        assert_equal Drar::Client::DISCUSSION_ANSWERS_PATH, server.calls.last.path
        params = last_params(server)
        assert_equal "301", params["discussion_thread_id"]
        assert_equal expected, params["sort"], flag
      end
    end
  end

  def test_list_discussion_thread_id_accepts_an_id_larger_than_int32
    with_server do |server|
      code, _output, error = run_cli(
        ["discussion-answers", "list", "--discussion-thread-id=2147483648"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal "2147483648", last_params(server)["discussion_thread_id"]
    end
  end

  def test_get_writes_every_field_of_one_answer
    with_server do |server|
      code, output, error = run_cli(["discussion-answers", "get", "401"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "Tighten the belts."
      assert_includes output, "maker-one"
      assert_includes output, "discussion_thread_id"
      assert_includes output, "correct"
      assert_equal "#{Drar::Client::DISCUSSION_ANSWERS_PATH}/401", server.calls.last.path

      code, output, error = run_cli(["discussion-answers", "get", "401", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert_equal %w[id discussion_thread_id content correct author is_curator_answer comments_count likes_count dislikes_count created_at updated_at], parsed.as_h.keys
      assert_equal "401", parsed["id"].as_s
      assert_equal "301", parsed["discussion_thread_id"].as_s
      assert_equal "true", parsed["correct"].as_s
      assert_nil parsed["is_curator_answer"].as_s?
    end
  end

  def test_get_of_an_unknown_answer_is_a_failure
    with_server do |server|
      code, output, error = run_cli(["discussion-answers", "get", "999"], api_env(server))

      assert_equal 1, code
      assert_empty output
      assert_match "unknown record", error
    end
  end

  def test_get_needs_one_argument
    code, output, error = run_cli(["discussion-answers", "get"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match "discussion-answers get needs one argument", error

    code, output, error = run_cli(["discussion-answers", "get", "1", "2"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match "discussion-answers get takes one argument", error
  end

  def test_create_sends_a_post_with_typed_fields
    with_server do |server|
      code, output, error = run_cli(
        ["discussion-answers", "create", "--discussion-thread-id=301", "--content=Tighten the belts."],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_match /id\s+402/, output

      call = server.calls.last
      assert_equal "POST", call.method
      assert_equal Drar::Client::DISCUSSION_ANSWERS_PATH, call.path

      body = JSON.parse(call.body.not_nil!)
      assert_equal %w[content discussion_thread_id], body.as_h.keys.sort!
      assert_equal 301, body["discussion_thread_id"].as_i
      assert_equal "Tighten the belts.", body["content"].as_s
    end
  end

  def test_create_requires_its_flags_before_the_api_call
    assert_usage(
      ["discussion-answers", "create", "--content=Tighten the belts."],
      "discussion-answers create needs --discussion-thread-id",
    )
    assert_usage(
      ["discussion-answers", "create", "--discussion-thread-id=301"],
      "discussion-answers create needs --content",
    )
  end

  def test_create_reports_every_missing_required_flag_at_once
    assert_usage(
      ["discussion-answers", "create"],
      "discussion-answers create needs --discussion-thread-id, --content",
    )
  end

  def test_create_rejects_empty_or_invalid_values_before_the_api_call
    assert_usage(
      ["discussion-answers", "create", "--discussion-thread-id=301", "--content="],
      "--content needs a value",
    )
    ["0", "-1", "abc"].each do |value|
      assert_usage(
        ["discussion-answers", "create", "--discussion-thread-id=#{value}", "--content=Tighten the belts."],
        "--discussion-thread-id needs a positive number",
      )
    end
  end

  def test_update_sends_a_put_with_the_content
    with_server do |server|
      code, output, error = run_cli(
        ["discussion-answers", "update", "401", "--content=Tighten the belts and screws."],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_match /id\s+401/, output

      call = server.calls.last
      assert_equal "PUT", call.method
      assert_equal "#{Drar::Client::DISCUSSION_ANSWERS_PATH}/401", call.path

      body = JSON.parse(call.body.not_nil!)
      assert_equal ["content"], body.as_h.keys
      assert_equal "Tighten the belts and screws.", body["content"].as_s
    end
  end

  def test_update_requires_content_before_the_api_call
    assert_usage(["discussion-answers", "update", "401"], "discussion-answers update needs --content")
    assert_usage(["discussion-answers", "update", "401", "--content="], "--content needs a value")
  end

  def test_delete_sends_a_delete_and_prints_the_id
    with_server do |server|
      code, output, error = run_cli(["discussion-answers", "delete", "401"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_match /id\s+401/, output

      call = server.calls.last
      assert_equal "DELETE", call.method
      assert_equal "#{Drar::Client::DISCUSSION_ANSWERS_PATH}/401", call.path
      assert_empty server.discussion_answer_records
    end
  end

  def test_like_and_dislike_send_a_put_to_the_vote_paths_and_print_the_id
    with_server do |server|
      {"like", "dislike"}.each do |action|
        code, output, error = run_cli(["discussion-answers", action, "401"], api_env(server))

        assert_equal 0, code
        assert_empty error
        assert_match /id\s+401/, output

        call = server.calls.last
        assert_equal "PUT", call.method
        assert_equal "#{Drar::Client::DISCUSSION_ANSWERS_PATH}/401/#{action}", call.path
      end
    end
  end

  def test_the_resource_help_lists_the_actions
    code, output, error = run_cli(["discussion-answers", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "USAGE"
    assert_includes output, "drarctl discussion-answers <command> [flags]"
    %w[list get create update delete like dislike].each do |action|
      assert_includes output, "#{action}:"
    end
  end

  def test_client_discussion_answers_returns_a_page_of_answers
    Drar::Fake::Server.run do |server|
      page = server.client.discussion_answers

      assert_equal 1, page.page
      assert_equal 1, page.records.size
      assert_equal 1, page.total_count
      assert_equal 1, page.total_pages
      assert_equal 401, page.records.first["id"].as_i
      assert_equal 301, page.records.first["discussion_thread_id"].as_i
      assert_equal Drar::Client::DISCUSSION_ANSWERS_PATH, server.calls.last.path
      assert_equal "page=1&per_page=30", server.calls.last.query
    end
  end

  def test_client_discussion_answers_sends_page_per_page_filters_and_sort
    Drar::Fake::Server.run do |server|
      page = server.client.discussion_answers(
        page: 2,
        per_page: 1,
        filters: {"discussion_thread_id" => "301", "sort" => "-created_at"},
      )

      assert_equal 2, page.page
      assert_empty page.records
      assert_equal 1, page.total_count
      assert_equal 1, page.total_pages

      params = URI::Params.parse(server.calls.last.query || "")
      assert_equal "2", params["page"]
      assert_equal "1", params["per_page"]
      assert_equal "301", params["discussion_thread_id"]
      assert_equal "-created_at", params["sort"]
    end
  end

  def test_client_discussion_answer_returns_one_answer
    Drar::Fake::Server.run do |server|
      json = server.client.discussion_answer(401)

      assert_equal 401, json["id"].as_i
      assert_equal "Tighten the belts.", json["content"].as_s
      assert_equal Drar::Client::DISCUSSION_ANSWERS_PATH + "/401", server.calls.last.path
    end
  end

  def test_client_create_discussion_answer_returns_the_new_id
    Drar::Fake::Server.run do |server|
      created = server.client.create_discussion_answer({
        "discussion_thread_id" => "301",
        "content"              => "A new answer",
      })

      assert_equal 402, created["id"].as_i
      assert_equal "POST", server.calls.last.method
      assert_equal Drar::Client::DISCUSSION_ANSWERS_PATH, server.calls.last.path
      record = server.discussion_answer_records.last
      assert_equal "A new answer", record["content"].as_s
      assert_equal 301, record["discussion_thread_id"].as_i
    end
  end

  def test_client_update_discussion_answer_puts_the_fields
    Drar::Fake::Server.run do |server|
      response = server.client.update_discussion_answer(401, {"content" => "Changed"})

      assert response["success"].as_bool
      assert_equal "PUT", server.calls.last.method
      assert_equal Drar::Client::DISCUSSION_ANSWERS_PATH + "/401", server.calls.last.path
      assert_equal %({"content":"Changed"}), server.calls.last.body
      record = server.discussion_answer_records.find { |entry| entry["id"].as_i == 401 }.not_nil!
      assert_equal "Changed", record["content"].as_s
    end
  end

  def test_client_delete_discussion_answer_deletes_the_record
    Drar::Fake::Server.run do |server|
      response = server.client.delete_discussion_answer(401)

      assert response["success"].as_bool
      assert_equal "DELETE", server.calls.last.method
      assert_equal Drar::Client::DISCUSSION_ANSWERS_PATH + "/401", server.calls.last.path
      assert_empty server.discussion_answer_records
    end
  end

  def test_client_like_and_dislike_discussion_answer_vote
    Drar::Fake::Server.run do |server|
      response = server.client.like_discussion_answer(401)

      assert response["success"].as_bool
      assert_equal "PUT", server.calls.last.method
      assert_equal Drar::Client::DISCUSSION_ANSWERS_PATH + "/401/like", server.calls.last.path
      record = server.discussion_answer_records.find { |entry| entry["id"].as_i == 401 }.not_nil!
      assert_equal 3, record["likes_count"].as_i

      response = server.client.dislike_discussion_answer(401)

      assert response["success"].as_bool
      assert_equal Drar::Client::DISCUSSION_ANSWERS_PATH + "/401/dislike", server.calls.last.path
      assert_equal 1, record["dislikes_count"].as_i
    end
  end
end
