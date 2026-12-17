require "json"
require "minitest/autorun"

require "../../cli"
require "../test_helper"

# :nodoc:
class CLICommandsFulfillmentRequestsTest < Minitest::Test
  include Drar::CLI::TestHelper

  def no_env : Hash(String, String)
    Hash(String, String).new
  end

  def test_list_writes_one_aligned_row_per_fulfillment_request
    with_server do |server|
      code, output, error = run_cli(["fulfillment-requests", "list"], api_env(server))

      expected = <<-TEXT
        ID  STATE     REQUEST  PRODUCT     RESERVED  PRINTED  SHIPPED  CREATED_AT            UPDATED_AT
        10  approved  1        Tourniquet  4         2        1        2026-11-30T10:00:00Z  2026-11-30T10:00:00Z
        TEXT

      assert_equal 0, code
      assert_equal "#{expected}\n", output
      assert_empty error
    end
  end

  def test_list_writes_no_page_footer
    with_server do |server|
      code, output, error = run_cli(["fulfillment-requests", "list"], api_env(server))

      assert_equal 0, code
      refute_includes output, "page "
      refute_match /^page \d+ of \d+/, output
      assert_empty error
    end
  end

  def test_list_asks_for_the_page_it_was_given
    with_server do |server|
      code, _output, _error = run_cli(
        ["fulfillment-requests", "list", "--page=1", "--per-page=5"],
        api_env(server),
      )

      assert_equal 0, code
      assert_equal "page=1&per_page=5", server.calls.last.query
    end
  end

  def test_list_asks_for_the_first_page_by_default
    with_server do |server|
      run_cli(["fulfillment-requests", "list"], api_env(server))

      assert_equal "page=1&per_page=25", server.calls.last.query
    end
  end

  def test_list_in_json_is_an_array_with_no_page_footer
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-requests", "list", "--format=json"],
        api_env(server),
      )
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert_equal 1, parsed.as_a.size
      assert_equal "10", parsed[0]["id"].as_s
      assert_equal "approved", parsed[0]["state"].as_s
      assert_equal "1", parsed[0]["request"].as_s
      assert_equal "Tourniquet", parsed[0]["product"].as_s
      assert_equal "4", parsed[0]["reserved"].as_s
      assert_equal "2026-11-30T10:00:00Z", parsed[0]["updated_at"].as_s
      refute_includes output, "page "
    end
  end

  def test_list_in_markdown_is_a_table
    with_server do |server|
      code, output, _error = run_cli(
        ["fulfillment-requests", "list", "--format=markdown"],
        api_env(server),
      )

      assert_equal 0, code
      assert_includes output, "| id  | state    | request | product    | reserved | printed | shipped | created_at           | updated_at           |"
      assert_includes output, "| 10  | approved | 1       | Tourniquet | 4        | 2       | 1       | 2026-11-30T10:00:00Z | 2026-11-30T10:00:00Z |"
    end
  end

  def test_list_with_no_records_says_so
    with_server do |server|
      server.fulfillment_request_records.clear

      code, output, error = run_cli(["fulfillment-requests", "list"], api_env(server))

      assert_equal 0, code
      assert_equal "No records.\n", output
      assert_empty error
    end
  end

  def test_list_with_missing_product_and_updated_at_renders_blank
    with_server do |server|
      server.fulfillment_request_records.clear
      server.fulfillment_request_records << JSON.parse(%({"id": 11, "state": "approved", "request": {"id": 2}, "reserved": 4, "printed": 2, "shipped": 1, "created_at": "2026-11-30T10:00:00Z"}))

      code, output, error = run_cli(["fulfillment-requests", "list"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "11  approved  2                 4         2        1        2026-11-30T10:00:00Z"
    end
  end

  def test_list_takes_no_arguments
    code, output, error = run_cli(["fulfillment-requests", "list", "10"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match "fulfillment-requests list takes no arguments", error
  end

  def test_get_help_names_the_resource_the_action_and_the_argument
    code, output, error = run_cli(["fulfillment-requests", "get", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "Usage: drarctl fulfillment-requests get <argument> [flags]"
    assert_includes output, "Get one fulfillment request"
  end

  def test_get_writes_every_field_of_one_fulfillment_request
    with_server do |server|
      code, output, error = run_cli(["fulfillment-requests", "get", "10"], api_env(server))

      expected = <<-TEXT
        id          10
        state       approved
        request     {"id":1,"product":{"name_uk":"Tourniquet"}}
        reserved    4
        printed     2
        shipped     1
        created_at  2026-11-30T10:00:00Z
        updated_at  2026-11-30T10:00:00Z
        TEXT

      assert_equal 0, code
      assert_equal "#{expected}\n", output
      assert_empty error
      assert_equal "#{Drar::Client::FULFILLMENT_REQUESTS_PATH}/10", server.calls.last.path
    end
  end

  def test_get_in_json_is_one_object
    with_server do |server|
      code, output, _error = run_cli(
        ["fulfillment-requests", "get", "10", "--format=json"],
        api_env(server),
      )
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_equal "10", parsed["id"].as_s
      assert_equal "approved", parsed["state"].as_s
      assert_equal %({"id":1,"product":{"name_uk":"Tourniquet"}}), parsed["request"].as_s
      assert_equal "4", parsed["reserved"].as_s
    end
  end

  def test_get_needs_one_argument
    code, output, error = run_cli(["fulfillment-requests", "get"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match "fulfillment-requests get needs one argument", error
  end

  def test_get_takes_one_argument
    code, output, error = run_cli(["fulfillment-requests", "get", "10", "11"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match "fulfillment-requests get takes one argument", error
  end

  def test_get_of_an_unknown_fulfillment_request_is_a_failure
    with_server do |server|
      code, output, error = run_cli(["fulfillment-requests", "get", "999"], api_env(server))

      assert_equal 1, code
      assert_empty output
      assert_match "404 Not Found", error
      assert_match "unknown record", error
    end
  end

  def test_list_without_credentials_exits_four
    with_server do |server|
      code, output, error = run_cli(["fulfillment-requests", "list"], signed_out_env(server))

      assert_equal 4, code
      assert_empty output
      assert_match "not signed in", error
    end
  end

  def test_list_with_a_refused_token_exits_four
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-requests", "list"],
        api_env(server, "not-the-token"),
      )

      assert_equal 4, code
      assert_empty output
      assert_match "refused the credentials", error
      assert_includes error, server.api_url
    end
  end

  def test_get_without_credentials_exits_four
    with_server do |server|
      code, output, error = run_cli(["fulfillment-requests", "get", "10"], signed_out_env(server))

      assert_equal 4, code
      assert_empty output
      assert_match "not signed in", error
    end
  end
end
