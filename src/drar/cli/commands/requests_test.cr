require "json"
require "minitest/autorun"

require "../../cli"
require "../test_helper"

# :nodoc:
class CLICommandsRequestsTest < Minitest::Test
  include Drar::CLI::TestHelper

  def no_env : Hash(String, String)
    Hash(String, String).new
  end

  def test_list_writes_one_aligned_row_per_request
    with_server do |server|
      code, output, error = run_cli(["requests", "list"], api_env(server))

      expected = <<-TEXT
        ID  TYPE   STATE      QUANTITY  PRODUCT     CREATED_AT
        1   print  confirmed  10        Tourniquet  2026-11-30T10:00:00Z
        2   print  reserved   5         Patch       2026-11-30T11:00:00Z
        TEXT

      assert_equal 0, code
      assert_equal "#{expected}\n", output
      assert_empty error
    end
  end

  def test_list_writes_no_page_footer
    with_server do |server|
      code, output, error = run_cli(["requests", "list"], api_env(server))

      assert_equal 0, code
      refute_includes output, "page "
      refute_match /^page \d+ of \d+/, output
      assert_empty error
    end
  end

  def test_verbose_traces_the_request_and_response
    with_server do |server|
      code, _output, error = run_cli(["requests", "list", "--verbose"], api_env(server))

      assert_equal 0, code
      assert_includes error, "Request method=GET "
      assert_includes error, "#{server.api_url}#{Drar::Client::REQUESTS_PATH}"
      assert_includes error, "Response status=200 OK"
      assert_includes error, %("User-Agent" => "#{Drar.user_agent}")
      assert_includes error, %("Authorization" => "Bearer #{server.access_token}")
      assert_includes error, server.access_token
      assert_equal 1, error.lines.count(&.includes?("Request method="))
      assert_equal 1, error.lines.count(&.includes?("Response status="))
      refute_includes error, "TRACE - > "
      refute_includes error, "TRACE - < "
    end
  end

  def test_list_sends_the_default_user_agent_accept_and_authorization
    with_server do |server|
      code, _output, error = run_cli(["requests", "list"], api_env(server))

      assert_equal 0, code
      assert_empty error

      headers = server.calls.last.headers
      assert_equal Drar.user_agent, headers["User-Agent"]?
      assert_equal "application/json", headers["Accept"]?
      assert_equal "Bearer #{server.access_token}", headers["Authorization"]?
    end
  end

  def test_list_asks_for_the_page_it_was_given
    with_server do |server|
      code, output, _error = run_cli(
        ["requests", "list", "--page=2", "--per-page=1"],
        api_env(server),
      )

      expected = <<-TEXT
        ID  TYPE   STATE     QUANTITY  PRODUCT  CREATED_AT
        2   print  reserved  5         Patch    2026-11-30T11:00:00Z
        TEXT

      assert_equal 0, code
      assert_equal "#{expected}\n", output
      assert_equal "page=2&per_page=1", server.calls.last.query
    end
  end

  def test_list_asks_for_the_first_page_by_default
    with_server do |server|
      run_cli(["requests", "list"], api_env(server))

      assert_equal "page=1&per_page=25", server.calls.last.query
    end
  end

  def test_list_in_json_is_an_array_with_no_page_footer
    with_server do |server|
      code, output, error = run_cli(["requests", "list", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert_equal 2, parsed.as_a.size
      assert_equal "1", parsed[0]["id"].as_s
      assert_equal "print", parsed[0]["type"].as_s
      assert_equal "confirmed", parsed[0]["state"].as_s
      assert_equal "10", parsed[0]["quantity"].as_s
      assert_equal "Tourniquet", parsed[0]["product"].as_s
      refute_includes output, "page "
    end
  end

  def test_list_in_markdown_is_a_table
    with_server do |server|
      code, output, _error = run_cli(["requests", "list", "--format=markdown"], api_env(server))

      assert_equal 0, code
      assert_includes output, "| id  | type  | state     | quantity | product    |"
      assert_includes output, "| type  "
      assert_includes output, "| state     "
      assert_includes output, "| quantity "
      assert_includes output, "| product    "
      assert_includes output, "| 1   | print | confirmed | 10       | Tourniquet |"
    end
  end

  def test_list_with_no_records_says_so
    with_server do |server|
      server.request_records.clear

      code, output, error = run_cli(["requests", "list"], api_env(server))

      assert_equal 0, code
      assert_equal "No records.\n", output
      assert_empty error
    end
  end

  def test_list_takes_no_arguments
    code, output, error = run_cli(["requests", "list", "1"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match "requests list takes no arguments", error
  end

  def test_get_help_names_the_resource_the_action_and_the_argument
    code, output, error = run_cli(["requests", "get", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "Usage: drarctl requests get <argument> [flags]"
    assert_includes output, "Get one request"
  end

  def test_get_writes_every_field_of_one_request
    with_server do |server|
      code, output, error = run_cli(["requests", "get", "1"], api_env(server))

      expected = <<-TEXT
        id                   1
        type                 print
        state                confirmed
        quantity             10
        product              {"name_uk":"Tourniquet"}
        product_print_specs  Tourniquet x 4, Patch x 6
        created_at           2026-11-30T10:00:00Z
        TEXT

      assert_equal 0, code
      assert_equal "#{expected}\n", output
      assert_empty error
      assert_equal "#{Drar::Client::REQUESTS_PATH}/1", server.calls.last.path
    end
  end

  def test_get_in_json_is_one_object
    with_server do |server|
      code, output, _error = run_cli(
        ["requests", "get", "2", "--format=json"],
        api_env(server),
      )
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_equal "2", parsed["id"].as_s
      assert_equal "reserved", parsed["state"].as_s
      assert_equal "5", parsed["quantity"].as_s
      assert_equal %({"name_uk":"Patch"}), parsed["product"].as_s
    end
  end

  def test_get_in_json_keeps_product_print_specs_as_strings
    with_server do |server|
      code, output, error = run_cli(
        ["requests", "get", "1", "--format=json"],
        api_env(server),
      )
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert_equal ["Tourniquet x 4", "Patch x 6"], parsed["product_print_specs"].as_a.map(&.as_s)
      assert_equal "1", parsed["id"].as_s
      assert_equal "print", parsed["type"].as_s
      assert_equal "confirmed", parsed["state"].as_s
      assert_equal "10", parsed["quantity"].as_s
    end
  end

  def test_get_in_markdown_joins_product_print_specs_in_its_column
    with_server do |server|
      code, output, error = run_cli(
        ["requests", "get", "1", "--format=markdown"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_includes output, "product_print_specs"
      assert_includes output, "| Tourniquet x 4, Patch x 6 |"
    end
  end

  def test_get_omits_product_print_specs_when_the_request_has_none
    with_server do |server|
      code, output, error = run_cli(["requests", "get", "2"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "reserved"
      assert_includes output, "Patch"
      refute_includes output, "product_print_specs"
    end
  end

  def test_get_handles_an_empty_product_print_specs_list
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 3, "type": "print", "state": "confirmed", "quantity": 1, "product_print_specs": [], "created_at": "2026-11-30T12:00:00Z"}))

      code, output, error = run_cli(["requests", "get", "3"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "confirmed"
      refute_includes output, "product_print_specs"
      refute_includes output, "{"

      code, output, error = run_cli(["requests", "get", "3", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      refute parsed.as_h.has_key?("product_print_specs")
      assert_equal "confirmed", parsed["state"].as_s

      code, output, error = run_cli(["requests", "get", "3", "--format=markdown"], api_env(server))

      assert_equal 0, code
      assert_empty error
      refute_includes output, "product_print_specs"
      assert_includes output, "confirmed"
    end
  end

  def test_get_omits_null_and_non_array_product_print_specs
    ["null", %("nope"), "{}"].each_with_index do |value, index|
      with_server do |server|
        id = 4 + index
        server.request_records << JSON.parse(%({"id": #{id}, "type": "print", "state": "confirmed", "quantity": 1, "product_print_specs": #{value}, "created_at": "2026-11-30T12:00:00Z"}))

        code, output, error = run_cli(["requests", "get", "#{id}"], api_env(server))

        assert_equal 0, code
        assert_empty error
        assert_includes output, "confirmed"
        refute_includes output, "product_print_specs"

        code, output, error = run_cli(["requests", "get", "#{id}", "--format=json"], api_env(server))
        parsed = JSON.parse(output)

        assert_equal 0, code
        assert_empty error
        refute parsed.as_h.has_key?("product_print_specs")
        assert_equal "print", parsed["type"].as_s

        code, output, error = run_cli(["requests", "get", "#{id}", "--format=markdown"], api_env(server))

        assert_equal 0, code
        assert_empty error
        refute_includes output, "product_print_specs"
        assert_includes output, "confirmed"
      end
    end
  end

  def test_get_handles_malformed_product_print_specs_entries
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 3, "type": "print", "state": "confirmed", "quantity": 1, "product_print_specs": ["not-a-spec", {"id": 103, "quantity": 2}, {"id": 104, "name_uk": {"x": 1}, "quantity": 4}, {"id": 105, "name": "", "name_uk": "Gauze", "quantity": 2}, {"quantity": 9}], "created_at": "2026-11-30T12:00:00Z"}))

      code, output, error = run_cli(["requests", "get", "3"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "confirmed"
      assert_includes output, "product_print_specs  103 x 2, 104 x 4, Gauze x 2\n"
      refute_includes output, "{"
      refute_includes output, "["
      refute_includes output, "9"

      code, output, error = run_cli(["requests", "get", "3", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert_equal ["103 x 2", "104 x 4", "Gauze x 2"], parsed["product_print_specs"].as_a.map(&.as_s)

      code, output, error = run_cli(["requests", "get", "3", "--format=markdown"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "| 103 x 2, 104 x 4, Gauze x 2 |"
      refute_includes output, "{"
      refute_includes output, "["
      refute_includes output, "9"
    end
  end

  def test_get_needs_one_argument
    code, output, error = run_cli(["requests", "get"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match "requests get needs one argument", error
  end

  def test_get_takes_one_argument
    code, output, error = run_cli(["requests", "get", "1", "2"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match "requests get takes one argument", error
  end

  def test_get_of_an_unknown_request_is_a_failure
    with_server do |server|
      code, output, error = run_cli(["requests", "get", "999"], api_env(server))

      assert_equal 1, code
      assert_empty output
      assert_match "404 Not Found", error
      assert_match "unknown record", error
    end
  end

  def test_list_without_credentials_exits_four
    with_server do |server|
      code, output, error = run_cli(["requests", "list"], signed_out_env(server))

      assert_equal 4, code
      assert_empty output
      assert_match "not signed in", error
    end
  end

  def test_list_with_a_refused_token_exits_four
    with_server do |server|
      code, output, error = run_cli(["requests", "list"], api_env(server, "not-the-token"))

      assert_equal 4, code
      assert_empty output
      assert_match "refused the credentials", error
      assert_includes error, server.api_url
    end
  end

  def test_get_without_credentials_exits_four
    with_server do |server|
      code, output, error = run_cli(["requests", "get", "1"], signed_out_env(server))

      assert_equal 4, code
      assert_empty output
      assert_match "not signed in", error
    end
  end

  def test_an_unreachable_api_is_a_failure_not_an_unhandled_error
    code, output, error = run_cli(
      ["requests", "list", "--api-url=http://127.0.0.1:1"],
      {"DRAR_ACCESS_TOKEN" => "some-token"},
    )

    assert_equal 1, code
    assert_empty output
    assert_match "could not reach", error
    refute_match "Socket::ConnectError", error
    refute_match "Unhandled", error
  end

  def test_an_api_url_without_a_host_is_a_usage_error
    code, output, error = run_cli(["requests", "list", "--api-url=notaurl"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match "--api-url is not a usable URL", error
    assert_match "notaurl", error
  end

  def test_an_unknown_format_is_refused_before_the_api_is_read
    with_server do |server|
      code, output, error = run_cli(["requests", "list", "--format=yaml"], signed_out_env(server))

      assert_equal 2, code
      assert_empty output
      assert_match "unknown format", error
      assert_empty server.calls
    end
  end
end
