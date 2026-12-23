require "json"
require "minitest/autorun"
require "uri"

require "../../cli"
require "../test_helper"

# :nodoc:
class CLICommandsDiscussionThreadsTest < Minitest::Test
  include Drar::CLI::TestHelper

  def no_env : Hash(String, String)
    Hash(String, String).new
  end

  # The filters every thread list needs.
  FILTERS = ["--discussable-type=Product", "--discussable-id=1"]

  # The required flags of `discussion-threads create` and a valid value for each.
  REQUIRED_CREATE_FLAGS = [
    {"discussable-type", "Product"},
    {"discussable-id", "P12345"},
    {"title", "Layer shifting"},
    {"content", "The layers shift on tall prints."},
  ]

  # Runs `discussion-threads create` with every required flag and the values in
  # *replacements*, with optional flags in *replacements* appended.
  private def create_args(
    replacements : Hash(String, String) = Hash(String, String).new,
  ) : Array(String)
    args = ["discussion-threads", "create"]
    REQUIRED_CREATE_FLAGS.each do |flag, value|
      args << "--#{flag}=#{replacements.fetch(flag, value)}"
    end
    replacements.each do |flag, value|
      next if REQUIRED_CREATE_FLAGS.any? { |name, _| name == flag }
      args << "--#{flag}=#{value}"
    end
    args
  end

  # Runs `discussion-threads create` with every required flag except *missing*.
  private def create_args_without(missing : String) : Array(String)
    args = ["discussion-threads", "create"]
    REQUIRED_CREATE_FLAGS.each do |flag, value|
      next if flag == missing
      args << "--#{flag}=#{value}"
    end
    args
  end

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

  def test_list_writes_one_aligned_row_per_thread
    with_server do |server|
      code, output, error = run_cli(["discussion-threads", "list"] + FILTERS, api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 1 of 1 discussion-threads", output.lines.first
      assert_includes output, "ID"
      assert_includes output, "TITLE"
      assert_includes output, "301"
      assert_includes output, "Layer shifting"
      assert_includes output, "maker-one"
    end
  end

  def test_list_in_json_is_an_array_of_thread_objects
    with_server do |server|
      code, output, error = run_cli(["discussion-threads", "list", "--format=json"] + FILTERS, api_env(server))
      parsed = JSON.parse(output).as_a

      assert_equal 0, code
      assert_empty error
      assert_equal 1, parsed.size
      assert_equal %w[id title author answers_count comments_count likes_count dislikes_count created_at], parsed[0].as_h.keys
      assert_equal "301", parsed[0]["id"].as_s
      assert_equal "Layer shifting", parsed[0]["title"].as_s
      assert_equal "maker-one", parsed[0]["author"].as_s
      assert_equal "1", parsed[0]["answers_count"].as_s
      assert_equal "2", parsed[0]["comments_count"].as_s
      assert_equal "3", parsed[0]["likes_count"].as_s
      assert_equal "0", parsed[0]["dislikes_count"].as_s
    end
  end

  def test_list_in_markdown_is_a_table
    with_server do |server|
      code, output, error = run_cli(["discussion-threads", "list", "--format=markdown"] + FILTERS, api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "| id "
      assert_includes output, "| title"
      assert_includes output, "Layer shifting"
      assert_includes output, "---:"
    end
  end

  def test_an_empty_list_says_no_records_in_text_and_is_empty_json_and_markdown
    with_server do |server|
      server.discussion_thread_records.clear

      code, output, error = run_cli(["discussion-threads", "list"] + FILTERS, api_env(server))

      assert_equal 0, code
      assert_equal "Showing 0 of 0 discussion-threads\nNo records.\n", output
      assert_empty error

      code, output, error = run_cli(["discussion-threads", "list", "--format=json"] + FILTERS, api_env(server))

      assert_equal 0, code
      assert_equal "[]\n", output
      assert_empty error

      code, output, error = run_cli(["discussion-threads", "list", "--format=markdown"] + FILTERS, api_env(server))

      assert_equal 0, code
      assert_equal "", output
      assert_empty error
    end
  end

  def test_list_asks_for_the_page_and_limit_it_was_given
    with_server do |server|
      code, _output, error = run_cli(
        ["discussion-threads", "list", "--page=2", "--limit=1"] + FILTERS,
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      params = last_params(server)
      assert_equal "2", params["page"]
      assert_equal "1", params["per_page"]
    end
  end

  def test_list_asks_for_the_first_page_by_default
    with_server do |server|
      run_cli(["discussion-threads", "list"] + FILTERS, api_env(server))

      params = last_params(server)
      assert_equal "1", params["page"]
      assert_equal "30", params["per_page"]
    end
  end

  def test_list_requires_discussable_type_and_id_before_the_api_call
    assert_usage(["discussion-threads", "list"], "discussion-threads list needs --discussable-type")
    assert_usage(["discussion-threads", "list", "--discussable-type=Product"], "discussion-threads list needs --discussable-id")
    assert_usage(["discussion-threads", "list", "--discussable-id=1"], "discussion-threads list needs --discussable-type")
  end

  def test_list_rejects_an_unknown_discussable_type
    assert_usage(
      ["discussion-threads", "list", "--discussable-type=Bogus", "--discussable-id=1"],
      "--discussable-type must be one of Product, Printer, Feedback",
    )
  end

  def test_list_rejects_empty_filter_values
    assert_usage(["discussion-threads", "list", "--discussable-type="], "--discussable-type needs a value")
    assert_usage(["discussion-threads", "list", "--discussable-type=Product", "--discussable-id="], "--discussable-id needs a value")
  end

  def test_list_sends_the_filters_and_sort_as_query_parameters
    {"--sort=-created_at" => "-created_at", "--sort=created_at,-id" => "created_at,-id"}.each do |flag, expected|
      with_server do |server|
        code, _output, error = run_cli(
          ["discussion-threads", "list", "--discussable-type=Printer", "--discussable-id=7", flag],
          api_env(server),
        )

        assert_equal 0, code, flag
        assert_empty error, flag
        assert_equal Drar::Client::DISCUSSION_THREADS_PATH, server.calls.last.path
        params = last_params(server)
        assert_equal "Printer", params["discussable_type"]
        assert_equal "7", params["discussable_id"]
        assert_equal expected, params["sort"], flag
      end
    end
  end

  def test_get_writes_every_field_of_one_thread
    with_server do |server|
      code, output, error = run_cli(["discussion-threads", "get", "301"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "Layer shifting"
      assert_includes output, "The layers shift on tall prints."
      assert_includes output, "maker-one"
      assert_includes output, "answers_count"
      assert_includes output, "dislikes_count"
      assert_equal "#{Drar::Client::DISCUSSION_THREADS_PATH}/301", server.calls.last.path

      code, output, error = run_cli(["discussion-threads", "get", "301", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert_equal %w[id title content author is_curator_answer answers_count comments_count likes_count dislikes_count created_at updated_at], parsed.as_h.keys
      assert_equal "301", parsed["id"].as_s
      assert_nil parsed["is_curator_answer"].as_s?
    end
  end

  def test_get_of_an_unknown_thread_is_a_failure
    with_server do |server|
      code, output, error = run_cli(["discussion-threads", "get", "999"], api_env(server))

      assert_equal 1, code
      assert_empty output
      assert_match "unknown record", error
    end
  end

  def test_get_needs_one_argument
    code, output, error = run_cli(["discussion-threads", "get"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match "discussion-threads get needs one argument", error

    code, output, error = run_cli(["discussion-threads", "get", "1", "2"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match "discussion-threads get takes one argument", error
  end

  def test_create_sends_a_post_with_the_provided_fields
    with_server do |server|
      code, output, error = run_cli(create_args, api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_match /id\s+303/, output

      call = server.calls.last
      assert_equal "POST", call.method
      assert_equal Drar::Client::DISCUSSION_THREADS_PATH, call.path

      body = JSON.parse(call.body.not_nil!)
      assert_equal %w[content discussable_id discussable_type title], body.as_h.keys.sort!
      assert_equal "Product", body["discussable_type"].as_s
      assert_equal "P12345", body["discussable_id"].as_s
      assert_equal "Layer shifting", body["title"].as_s
      assert_equal "The layers shift on tall prints.", body["content"].as_s
    end
  end

  def test_create_requires_every_required_flag_before_the_api_call
    REQUIRED_CREATE_FLAGS.each do |flag, _value|
      assert_usage(create_args_without(flag), "discussion-threads create needs --#{flag}")
    end
  end

  def test_create_reports_every_missing_required_flag_at_once
    assert_usage(
      ["discussion-threads", "create"],
      "discussion-threads create needs --discussable-type, --discussable-id, --title, --content",
    )
  end

  def test_create_rejects_empty_flag_values_before_the_api_call
    REQUIRED_CREATE_FLAGS.each do |flag, _value|
      assert_usage(create_args({flag => ""}), "--#{flag} needs a value")
    end
  end

  def test_create_rejects_an_unknown_discussable_type
    assert_usage(
      create_args({"discussable-type" => "Bogus"}),
      "--discussable-type must be one of Product, Printer, Feedback",
    )
  end

  def test_update_sends_a_put_with_only_the_provided_fields
    with_server do |server|
      code, output, error = run_cli(
        ["discussion-threads", "update", "301", "--title=Layer shifting on tall prints"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_match /id\s+301/, output

      call = server.calls.last
      assert_equal "PUT", call.method
      assert_equal "#{Drar::Client::DISCUSSION_THREADS_PATH}/301", call.path

      body = JSON.parse(call.body.not_nil!)
      assert_equal ["title"], body.as_h.keys
      assert_equal "Layer shifting on tall prints", body["title"].as_s
    end
  end

  def test_update_needs_at_least_one_field_before_the_api_call
    with_server do |server|
      code, output, error = run_cli(["discussion-threads", "update", "301"], api_env(server))

      assert_equal 2, code
      assert_empty output
      assert_includes error, "discussion-threads update needs at least one field"
      assert_empty server.calls
    end
  end

  def test_delete_sends_a_delete_and_prints_the_id
    with_server do |server|
      code, output, error = run_cli(["discussion-threads", "delete", "301"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_match /id\s+301/, output

      call = server.calls.last
      assert_equal "DELETE", call.method
      assert_equal "#{Drar::Client::DISCUSSION_THREADS_PATH}/301", call.path
      refute server.discussion_thread_records.any? { |record| record["id"].as_i == 301 }
    end
  end

  def test_like_and_dislike_send_a_put_to_the_vote_paths_and_print_the_id
    with_server do |server|
      {"like", "dislike"}.each do |action|
        code, output, error = run_cli(["discussion-threads", action, "301"], api_env(server))

        assert_equal 0, code
        assert_empty error
        assert_match /id\s+301/, output

        call = server.calls.last
        assert_equal "PUT", call.method
        assert_equal "#{Drar::Client::DISCUSSION_THREADS_PATH}/301/#{action}", call.path
      end
    end
  end

  def test_list_and_create_help_show_discussable_id_as_id_or_code
    %w[list create].each do |action|
      code, output, error = run_cli(["discussion-threads", action, "--help"], no_env)

      assert_equal 0, code, action
      assert_empty error, action
      assert_includes output, "--discussable-id=ID|CODE", action
    end
  end

  def test_discussable_id_accepts_a_number_and_a_product_code
    with_server do |server|
      code, _output, error = run_cli(
        ["discussion-threads", "list", "--discussable-type=Product", "--discussable-id=P12345"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal "P12345", last_params(server)["discussable_id"]
    end

    with_server do |server|
      code, _output, error = run_cli(create_args({"discussable-id" => "1"}), api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal Drar::Client::DISCUSSION_THREADS_PATH, server.calls.last.path
    end
  end

  def test_the_program_help_lists_the_three_discussion_resources
    code, output, error = run_cli(["--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "discussion-threads:"
    assert_includes output, "discussion-answers:"
    assert_includes output, "discussion-comments:"
    assert_includes output, "List, get, create, update, delete, like or dislike discussion threads"
  end

  def test_the_resource_help_lists_the_actions
    code, output, error = run_cli(["discussion-threads", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "USAGE"
    assert_includes output, "drarctl discussion-threads <command> [flags]"
    %w[list get create update delete like dislike].each do |action|
      assert_includes output, "#{action}:"
    end
  end

  def test_client_discussion_threads_returns_a_page_of_threads
    Drar::Fake::Server.run do |server|
      page = server.client.discussion_threads

      assert_equal 1, page.page
      assert_equal 2, page.records.size
      assert_equal 2, page.total_count
      assert_equal 1, page.total_pages
      assert_equal 301, page.records.first["id"].as_i
      assert_equal "Layer shifting", page.records.first["title"].as_s
      assert_equal Drar::Client::DISCUSSION_THREADS_PATH, server.calls.last.path
      assert_equal "page=1&per_page=30", server.calls.last.query
    end
  end

  def test_client_discussion_threads_sends_page_per_page_filters_and_sort
    Drar::Fake::Server.run do |server|
      page = server.client.discussion_threads(
        page: 1,
        per_page: 1,
        filters: {"discussable_type" => "Product", "discussable_id" => "1", "sort" => "-created_at"},
      )

      assert_equal 1, page.page
      assert_equal 1, page.records.size
      assert_equal 1, page.total_count
      assert_equal 1, page.total_pages
      assert_equal 301, page.records.first["id"].as_i

      params = URI::Params.parse(server.calls.last.query || "")
      assert_equal "1", params["page"]
      assert_equal "1", params["per_page"]
      assert_equal "Product", params["discussable_type"]
      assert_equal "1", params["discussable_id"]
      assert_equal "-created_at", params["sort"]
    end
  end

  def test_client_discussion_thread_returns_one_thread
    Drar::Fake::Server.run do |server|
      json = server.client.discussion_thread(301)

      assert_equal 301, json["id"].as_i
      assert_equal "Layer shifting", json["title"].as_s
      assert_equal Drar::Client::DISCUSSION_THREADS_PATH + "/301", server.calls.last.path
    end
  end

  def test_client_create_discussion_thread_returns_the_new_id
    Drar::Fake::Server.run do |server|
      created = server.client.create_discussion_thread({
        "discussable_type" => "Product",
        "discussable_id"   => "1",
        "title"            => "New thread",
        "content"          => "Body",
      })

      assert_equal 303, created["id"].as_i
      assert_equal "POST", server.calls.last.method
      assert_equal Drar::Client::DISCUSSION_THREADS_PATH, server.calls.last.path
      record = server.discussion_thread_records.last
      assert_equal "New thread", record["title"].as_s
      assert_equal 1, record["discussable_id"].as_i
    end
  end

  def test_client_update_discussion_thread_puts_the_fields
    Drar::Fake::Server.run do |server|
      response = server.client.update_discussion_thread(301, {"title" => "Changed"})

      assert response["success"].as_bool
      assert_equal "PUT", server.calls.last.method
      assert_equal Drar::Client::DISCUSSION_THREADS_PATH + "/301", server.calls.last.path
      assert_equal %({"title":"Changed"}), server.calls.last.body
      record = server.discussion_thread_records.find { |entry| entry["id"].as_i == 301 }.not_nil!
      assert_equal "Changed", record["title"].as_s
    end
  end

  def test_client_delete_discussion_thread_deletes_the_record
    Drar::Fake::Server.run do |server|
      response = server.client.delete_discussion_thread(301)

      assert response["success"].as_bool
      assert_equal "DELETE", server.calls.last.method
      assert_equal Drar::Client::DISCUSSION_THREADS_PATH + "/301", server.calls.last.path
      refute server.discussion_thread_records.any? { |entry| entry["id"].as_i == 301 }
    end
  end

  def test_client_like_and_dislike_discussion_thread_vote
    Drar::Fake::Server.run do |server|
      response = server.client.like_discussion_thread(301)

      assert response["success"].as_bool
      assert_equal "PUT", server.calls.last.method
      assert_equal Drar::Client::DISCUSSION_THREADS_PATH + "/301/like", server.calls.last.path
      record = server.discussion_thread_records.find { |entry| entry["id"].as_i == 301 }.not_nil!
      assert_equal 4, record["likes_count"].as_i

      response = server.client.dislike_discussion_thread(301)

      assert response["success"].as_bool
      assert_equal Drar::Client::DISCUSSION_THREADS_PATH + "/301/dislike", server.calls.last.path
      assert_equal 1, record["dislikes_count"].as_i
    end
  end
end
