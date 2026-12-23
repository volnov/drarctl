require "http/server"
require "json"
require "minitest/autorun"
require "socket"

require "../../cli"
require "../test_helper"

# :nodoc:
class CLICommandsFulfillmentReportsTest < Minitest::Test
  include Drar::CLI::TestHelper

  def no_env : Hash(String, String)
    Hash(String, String).new
  end

  def test_list_writes_one_aligned_row_per_fulfillment_report
    with_server do |server|
      code, output, error = run_cli(["fulfillment-reports", "list"], api_env(server))

      expected = <<-TEXT
        Showing 1 of 1 fulfillment-reports
        ID  REQUEST  QUANTITY_SENT  TTN             SHIPPING_METHOD  CREATED_AT
        --  -------  -------------  --------------  ---------------  --------------------
        20  1                    2  20450000000000  np               2026-11-30T12:00:00Z
        TEXT

      assert_equal 0, code
      assert_equal "#{expected}\n", output
      assert_empty error
    end
  end

  def test_list_writes_no_page_footer
    with_server do |server|
      code, output, error = run_cli(["fulfillment-reports", "list"], api_env(server))

      assert_equal 0, code
      assert_equal "Showing 1 of 1 fulfillment-reports", output.lines.first
      refute_includes output, "page "
      refute_match /^page \d+ of \d+/, output
      assert_empty error
    end
  end

  def test_list_asks_for_the_first_page_with_a_limit
    with_server do |server|
      code, _output, _error = run_cli(
        ["fulfillment-reports", "list", "--limit=10"],
        api_env(server),
      )

      assert_equal 0, code
      assert_equal "page=1&per_page=10", server.calls.last.query
    end
  end

  def test_list_asks_for_the_first_page_by_default
    with_server do |server|
      run_cli(["fulfillment-reports", "list"], api_env(server))

      assert_equal "page=1&per_page=30", server.calls.last.query
    end
  end

  def test_list_in_json_is_an_array_with_no_page_footer
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-reports", "list", "--format=json"],
        api_env(server),
      )
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert_equal 1, parsed.as_a.size
      assert_equal "20", parsed[0]["id"].as_s
      assert_equal "1", parsed[0]["request"].as_s
      assert_equal "2", parsed[0]["quantity_sent"].as_s
      assert_equal "20450000000000", parsed[0]["ttn"].as_s
      assert_equal "np", parsed[0]["shipping_method"].as_s
      refute_includes output, "page "
    end
  end

  def test_list_in_markdown_is_a_table
    with_server do |server|
      code, output, _error = run_cli(
        ["fulfillment-reports", "list", "--format=markdown"],
        api_env(server),
      )

      expected = <<-MARKDOWN
        | id  | request | quantity_sent | ttn            | shipping_method | created_at           |
        | --- | ------- | ------------: | -------------- | --------------- | -------------------- |
        | 20  | 1       |             2 | 20450000000000 | np              | 2026-11-30T12:00:00Z |
        MARKDOWN

      assert_equal 0, code
      assert_equal "#{expected}\n", output
    end
  end

  def test_list_right_aligns_quantity_sent_with_varying_widths_and_missing_values
    with_server do |server|
      server.fulfillment_report_records.clear
      server.fulfillment_report_records << JSON.parse(%({"id": 20, "request": {"id": 1}, "quantity_sent": 12345, "ttn": "20450000000000", "shipping_method": "np", "created_at": "2026-11-30T12:00:00Z"}))
      server.fulfillment_report_records << JSON.parse(%({"id": 21, "request": {"id": 2}, "created_at": "2026-11-30T13:00:00Z"}))

      code, output, error = run_cli(["fulfillment-reports", "list"], api_env(server))

      expected = <<-TEXT
        Showing 2 of 2 fulfillment-reports
        ID  REQUEST  QUANTITY_SENT  TTN             SHIPPING_METHOD  CREATED_AT
        --  -------  -------------  --------------  ---------------  --------------------
        20  1                12345  20450000000000  np               2026-11-30T12:00:00Z
        21  2                                                        2026-11-30T13:00:00Z
        TEXT

      assert_equal 0, code
      assert_equal "#{expected}\n", output
      assert_empty error

      code, output, error = run_cli(["fulfillment-reports", "list", "--format=markdown"], api_env(server))

      expected = <<-MARKDOWN
        | id  | request | quantity_sent | ttn            | shipping_method | created_at           |
        | --- | ------- | ------------: | -------------- | --------------- | -------------------- |
        | 20  | 1       |         12345 | 20450000000000 | np              | 2026-11-30T12:00:00Z |
        | 21  | 2       |               |                |                 | 2026-11-30T13:00:00Z |
        MARKDOWN

      assert_equal 0, code
      assert_equal "#{expected}\n", output
      assert_empty error
    end
  end

  def test_list_with_no_records_says_so
    with_server do |server|
      server.fulfillment_report_records.clear

      code, output, error = run_cli(["fulfillment-reports", "list"], api_env(server))

      assert_equal 0, code
      assert_equal "Showing 0 of 0 fulfillment-reports\nNo records.\n", output
      assert_empty error
    end
  end

  def test_list_takes_no_arguments
    code, output, error = run_cli(["fulfillment-reports", "list", "20"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match "fulfillment-reports list takes no arguments", error
  end

  def test_get_help_names_the_resource_the_action_and_the_argument
    code, output, error = run_cli(["fulfillment-reports", "get", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "Usage: drarctl fulfillment-reports get <id> [flags]"
    assert_includes output, "Get one fulfillment report"
  end

  def test_get_writes_every_field_of_one_fulfillment_report
    with_server do |server|
      code, output, error = run_cli(["fulfillment-reports", "get", "20"], api_env(server))

      expected = <<-TEXT
        id               20
        request          {"id":1}
        quantity_sent    2
        ttn              20450000000000
        shipping_method  np
        created_at       2026-11-30T12:00:00Z
        TEXT

      assert_equal 0, code
      assert_equal "#{expected}\n", output
      assert_empty error
      assert_equal "#{Drar::Client::FULFILLMENT_REPORTS_PATH}/20", server.calls.last.path
    end
  end

  def test_get_in_json_is_one_object
    with_server do |server|
      code, output, _error = run_cli(
        ["fulfillment-reports", "get", "20", "--format=json"],
        api_env(server),
      )
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_equal "20", parsed["id"].as_s
      assert_equal %({"id":1}), parsed["request"].as_s
      assert_equal "20450000000000", parsed["ttn"].as_s
      assert_equal "np", parsed["shipping_method"].as_s
    end
  end

  def test_get_needs_one_argument
    code, output, error = run_cli(["fulfillment-reports", "get"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match "fulfillment-reports get needs one argument", error
  end

  def test_get_takes_one_argument
    code, output, error = run_cli(["fulfillment-reports", "get", "20", "21"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match "fulfillment-reports get takes one argument", error
  end

  def test_get_refuses_an_id_that_is_not_a_positive_number_before_the_api_call
    ["0", "-1", "abc", "1.5", "2147483648"].each do |id|
      with_server do |server|
        code, output, error = run_cli(["fulfillment-reports", "get", "--", id], api_env(server))

        assert_equal 2, code
        assert_empty output
        assert_equal "drarctl: fulfillment-reports get id needs a positive number\n", error
        assert_empty server.calls
      end
    end
  end

  def test_get_of_an_unknown_fulfillment_report_is_a_failure
    with_server do |server|
      code, output, error = run_cli(["fulfillment-reports", "get", "999"], api_env(server))

      assert_equal 1, code
      assert_empty output
      assert_match "unknown record", error
    end
  end

  def test_list_without_credentials_exits_four
    with_server do |server|
      code, output, error = run_cli(["fulfillment-reports", "list"], signed_out_env(server))

      assert_equal 4, code
      assert_empty output
      assert_match "not signed in", error
    end
  end

  def test_list_with_a_refused_token_exits_four
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-reports", "list"],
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
      code, output, error = run_cli(["fulfillment-reports", "get", "20"], signed_out_env(server))

      assert_equal 4, code
      assert_empty output
      assert_match "not signed in", error
    end
  end

  # Asserts *args* fail as a usage error carrying *message*, before signing in
  # or calling the API.
  private def assert_create_usage(args : Array(String), message : String) : Nil
    with_server do |server|
      code, output, error = run_cli(args, signed_out_env(server))

      assert_equal 2, code
      assert_empty output
      assert_includes error, message
      assert_empty server.calls
    end
  end

  # An in-process server answering every request with *body* and *status*, for
  # response shapes the fake fulfillment endpoint cannot produce.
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

  def test_create_takes_no_arguments
    code, output, error = run_cli(["fulfillment-reports", "create", "10"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match "fulfillment-reports create takes no arguments", error
  end

  def test_create_needs_the_required_flags_before_the_api_call
    assert_create_usage(
      ["fulfillment-reports", "create", "--quantity=5"],
      "fulfillment-reports create needs --fulfillment-request-id",
    )
    assert_create_usage(
      ["fulfillment-reports", "create", "--fulfillment-request-id=10"],
      "fulfillment-reports create needs --quantity",
    )
  end

  def test_create_rejects_empty_flag_values_before_the_api_call
    {
      ["fulfillment-reports", "create", "--fulfillment-request-id=", "--quantity=5"]                 => "--fulfillment-request-id needs a value",
      ["fulfillment-reports", "create", "--fulfillment-request-id=10", "--quantity="]                => "--quantity needs a value",
      ["fulfillment-reports", "create", "--fulfillment-request-id=10", "--quantity=5", "--comment="] => "--comment needs a value",
    }.each do |args, message|
      assert_create_usage(args, message)
    end
  end

  def test_create_rejects_invalid_fulfillment_request_ids_before_the_api_call
    ["0", "-1", "abc", "1.5"].each do |value|
      assert_create_usage(
        ["fulfillment-reports", "create", "--fulfillment-request-id=#{value}", "--quantity=5"],
        "--fulfillment-request-id needs a positive number",
      )
    end
  end

  def test_create_rejects_invalid_quantities_before_the_api_call
    ["0", "-1", "abc", "1.5"].each do |value|
      assert_create_usage(
        ["fulfillment-reports", "create", "--fulfillment-request-id=10", "--quantity=#{value}"],
        "--quantity needs a positive number",
      )
    end

    assert_create_usage(
      ["fulfillment-reports", "create", "--fulfillment-request-id=10", "--quantity=100001"],
      "--quantity must be at most 100000",
    )
  end

  def test_create_rejects_a_comment_longer_than_2000_characters_before_the_api_call
    with_server do |server|
      code, output, error = run_cli(
        [
          "fulfillment-reports", "create",
          "--fulfillment-request-id=10",
          "--quantity=5",
          "--comment=#{"a" * 2001}",
        ],
        signed_out_env(server),
      )

      assert_equal 2, code
      assert_empty output
      assert_includes error, "--comment"
      assert_includes error, "2000"
      assert_empty server.calls
    end
  end

  def test_create_accepts_quantity_bounds
    ["1", "100000"].each do |value|
      with_server do |server|
        code, _output, error = run_cli(
          ["fulfillment-reports", "create", "--fulfillment-request-id=10", "--quantity=#{value}"],
          api_env(server),
        )

        assert_equal 0, code, value
        assert_empty error, value
        body = JSON.parse(server.calls.last.body.not_nil!)
        assert_equal value.to_i, body["quantity_sent"].as_i, value
      end
    end
  end

  def test_create_accepts_a_2000_character_comment
    with_server do |server|
      comment = "a" * 2000
      code, _output, error = run_cli(
        [
          "fulfillment-reports", "create",
          "--fulfillment-request-id=10",
          "--quantity=5",
          "--comment=#{comment}",
        ],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      body = JSON.parse(server.calls.last.body.not_nil!)
      assert_equal comment, body["fulfillment_request_comment"].as_s
    end
  end

  def test_create_sends_only_the_required_fields_by_default
    with_server do |server|
      code, _output, error = run_cli(
        ["fulfillment-reports", "create", "--fulfillment-request-id=10", "--quantity=5"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal 1, server.calls.size
      call = server.calls.last
      assert_equal "POST", call.method
      assert_equal "/api/fulfillment_reports", call.path
      assert_equal "Bearer fake-access-token", call.headers["Authorization"]?

      body = JSON.parse(call.body.not_nil!)
      assert_equal %w[fulfillment_request_id quantity_sent], body.as_h.keys.sort!
      assert_equal 10, body["fulfillment_request_id"].as_i
      assert_equal 5, body["quantity_sent"].as_i
    end
  end

  def test_create_rejects_old_long_flags_as_unknown_flags_before_the_api_call
    [
      ["--fulfillment-request=10", "--quantity=5"],
      ["--fulfillment-request-id=10", "--quantity-sent=5"],
      ["--fulfillment-request-id=10", "--quantity=5", "--shipping-method=np"],
      ["--fulfillment-request-id=10", "--quantity=5", "--shipping=np"],
      ["--fulfillment-request-id=10", "--quantity=5", "--fulfillment-request-comment=test"],
      ["--fulfillment-request-id=10", "--quantity=5", "--ttn=20450000000001"],
    ].each do |flags|
      with_server do |server|
        code, output, error = run_cli(
          ["fulfillment-reports", "create"] + flags,
          api_env(server),
        )

        assert_equal 2, code, flags.join(" ")
        assert_empty output, flags.join(" ")
        assert_includes error, "unknown flag", flags.join(" ")
        assert_empty server.calls, flags.join(" ")
      end
    end
  end

  def test_create_sends_the_optional_fields_with_json_types
    with_server do |server|
      code, _output, error = run_cli(
        [
          "fulfillment-reports", "create",
          "--fulfillment-request-id=10",
          "--quantity=7",
          "--comment=Looks good",
        ],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      body = JSON.parse(server.calls.last.body.not_nil!)
      assert_equal %w[
        fulfillment_request_comment
        fulfillment_request_id
        quantity_sent
      ], body.as_h.keys.sort!
      assert_equal 10, body["fulfillment_request_id"].as_i
      assert_equal 7, body["quantity_sent"].as_i
      assert_equal "Looks good", body["fulfillment_request_comment"].as_s
    end
  end

  def test_create_writes_the_created_fulfillment_report_in_text
    with_server do |server|
      code, output, error = run_cli(
        [
          "fulfillment-reports", "create",
          "--fulfillment-request-id=10",
          "--quantity=5",
          "--comment=Looks good",
        ],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error

      rows = {} of String => String
      output.each_line do |line|
        parts = line.strip.split(/\s+/, 2)
        rows[parts[0]] = parts[1]? || ""
      end

      %w[
        id code quality quality_notes pressman_quantity_sent quantity_sent
        product_print_weight weight ttn ttn_status shipping_method
        fulfillment_request_comment fulfillment_request request request_product
        images check_quality_images tracking_entries created_at
      ].each do |field|
        assert rows.has_key?(field), "the text output is missing #{field}:\n#{output}"
      end

      assert_equal "21", rows["id"]
      assert_equal "5", rows["quantity_sent"]
      assert_equal "", rows["ttn"]
      assert_equal "np", rows["shipping_method"]
      assert_equal "Looks good", rows["fulfillment_request_comment"]

      get_code, get_output, get_error = run_cli(["fulfillment-reports", "get", "21"], api_env(server))
      assert_equal 0, get_code
      assert_empty get_error
      assert_equal get_output, output
    end
  end

  def test_create_in_json_writes_the_created_fulfillment_report_as_a_record
    with_server do |server|
      code, output, error = run_cli(
        [
          "fulfillment-reports", "create",
          "--fulfillment-request-id=10",
          "--quantity=5",
          "--comment=Looks good",
          "--format=json",
        ],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      parsed = JSON.parse(output)

      %w[
        id code quality quality_notes pressman_quantity_sent quantity_sent
        product_print_weight weight ttn ttn_status shipping_method
        fulfillment_request_comment fulfillment_request request request_product
        images check_quality_images tracking_entries created_at
      ].each do |field|
        assert parsed.as_h.has_key?(field), "the JSON output is missing #{field}:\n#{output}"
      end

      assert_equal "21", parsed["id"].as_s
      assert_equal "5", parsed["quantity_sent"].as_s
      assert_nil parsed["ttn"].raw
      assert_equal "np", parsed["shipping_method"].as_s
      assert_equal "Looks good", parsed["fulfillment_request_comment"].as_s

      parsed.as_h.each do |field, value|
        case value.raw
        when String, Nil
        when Array
          value.as_a.each do |entry|
            assert_instance_of String, entry.raw, "#{field} array entries should be strings"
          end
        else
          flunk "#{field} should be text or a list of text, got #{value.raw.class}"
        end
      end

      get_code, get_output, get_error = run_cli(
        ["fulfillment-reports", "get", "21", "--format=json"],
        api_env(server),
      )
      assert_equal 0, get_code
      assert_empty get_error
      assert_equal get_output, output
    end
  end

  def test_create_in_markdown_writes_the_created_fulfillment_report_as_a_table
    with_server do |server|
      code, output, error = run_cli(
        [
          "fulfillment-reports", "create",
          "--fulfillment-request-id=10",
          "--quantity=5",
          "--comment=Looks good",
          "--format=markdown",
        ],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      lines = output.chomp.split("\n")
      assert_equal 3, lines.size

      header = lines[0].split('|').map(&.strip).reject(&.empty?)
      %w[
        id code quality quality_notes pressman_quantity_sent quantity_sent
        product_print_weight weight ttn ttn_status shipping_method
        fulfillment_request_comment fulfillment_request request request_product
        images check_quality_images tracking_entries created_at
      ].each do |field|
        assert_includes header, field
      end
      assert_includes lines[1], "---:"
      assert_includes lines[2], "21"
      assert_includes lines[2], "np"
      assert_includes lines[2], "Looks good"

      get_code, get_output, get_error = run_cli(
        ["fulfillment-reports", "get", "21", "--format=markdown"],
        api_env(server),
      )
      assert_equal 0, get_code
      assert_empty get_error
      assert_equal get_output, output
    end
  end

  def test_create_of_an_unknown_fulfillment_request_is_a_failure
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-reports", "create", "--fulfillment-request-id=999", "--quantity=5"],
        api_env(server),
      )

      assert_equal 1, code
      assert_empty output
      assert_match "unknown record", error
      assert_equal "/api/fulfillment_reports", server.calls.last.path
    end
  end

  def test_create_maps_server_field_errors_to_flags
    body = <<-JSON
      {"success":false,"error":{"fields":{"fulfillment_request_id":[{"code":"invalid","message":"is invalid"}],"quantity_sent":[{"code":"invalid","message":"is invalid"}],"fulfillment_request_comment":[{"code":"invalid","message":"is invalid"}]}}}
      JSON
    with_json_stub(body, HTTP::Status::UNPROCESSABLE_ENTITY) do |url|
      env = {"DRAR_API_URL" => url, "DRAR_ACCESS_TOKEN" => "some-token"}
      code, output, error = run_cli(
        [
          "fulfillment-reports", "create",
          "--fulfillment-request-id=10",
          "--quantity=5",
          "--comment=Looks good",
        ],
        env,
      )

      assert_equal 1, code
      assert_empty output
      assert_equal(
        "drarctl: fulfillment-reports create: the server rejected these values\n" \
        "* --fulfillment-request-id=10: is invalid\n" \
        "* --quantity=5 (quantity_sent): is invalid\n" \
        "* --comment=Looks good (fulfillment_request_comment): is invalid\n",
        error,
      )
    end
  end

  def test_create_without_credentials_exits_four_without_calling_the_api
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-reports", "create", "--fulfillment-request-id=10", "--quantity=5"],
        signed_out_env(server),
      )

      assert_equal 4, code
      assert_empty output
      assert_match "not signed in", error
      assert_empty server.calls
    end
  end

  def test_create_with_a_refused_token_exits_four
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-reports", "create", "--fulfillment-request-id=10", "--quantity=5"],
        api_env(server, "not-the-token"),
      )

      assert_equal 4, code
      assert_empty output
      assert_match "refused the credentials", error
      assert_includes error, server.api_url
      assert_equal 1, server.calls.size
      assert_equal "/api/fulfillment_reports", server.calls.last.path
    end
  end

  def test_create_help_names_the_usage_summary_flags_and_examples
    code, output, error = run_cli(["fulfillment-reports", "create", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "Usage: drarctl fulfillment-reports create [flags]"
    assert_includes output, "Create a fulfillment report"
    [
      "--fulfillment-request-id=ID",
      "--quantity=N",
      "--comment=TEXT",
    ].each do |flag|
      assert_includes output, flag
    end
    [
      "--request",
      "--fulfillment-request=",
      "--quantity-sent",
      "--shipping",
      "--shipping-method",
      "--fulfillment-request-comment",
      "--ttn",
    ].each do |old_flag|
      refute_includes output, old_flag
    end
    assert_includes output, "\nEXAMPLES\n"
    examples = output.lines.select { |line| line.starts_with?("  $ drarctl fulfillment-reports create ") }
    refute_empty examples, "expected an example for fulfillment-reports create:\n#{output}"
    assert examples.any?(&.includes?("--fulfillment-request-id")), "expected an example with --fulfillment-request-id:\n#{output}"
    assert examples.any?(&.includes?("--quantity")), "expected an example with --quantity:\n#{output}"
  end

  def test_the_resource_help_lists_create
    code, output, error = run_cli(["fulfillment-reports", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "create:"
    assert_includes output, "Create a fulfillment report"
  end

  # Asserts *args* fail as a usage error carrying *message*, before signing in
  # or calling the API.
  private def assert_update_usage(args : Array(String), message : String) : Nil
    with_server do |server|
      code, output, error = run_cli(args, signed_out_env(server))

      assert_equal 2, code
      assert_empty output
      assert_includes error, message
      assert_empty server.calls
    end
  end

  def test_update_needs_one_argument
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-reports", "update", "--ttn=20450000000001"],
        api_env(server),
      )

      assert_equal 2, code
      assert_empty output
      assert_includes error, "fulfillment-reports update needs one argument"
      assert_empty server.calls
    end
  end

  def test_update_takes_one_argument
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-reports", "update", "20", "21", "--ttn=20450000000001"],
        api_env(server),
      )

      assert_equal 2, code
      assert_empty output
      assert_includes error, "fulfillment-reports update takes one argument"
      assert_empty server.calls
    end
  end

  def test_update_refuses_an_id_that_is_not_a_positive_number_before_the_api_call
    ["0", "-1", "abc", "1.5", "2147483648"].each do |id|
      with_server do |server|
        code, output, error = run_cli(
          ["fulfillment-reports", "update", "--ttn=20450000000001", "--", id],
          api_env(server),
        )

        assert_equal 2, code
        assert_empty output
        assert_equal "drarctl: fulfillment-reports update id needs a positive number\n", error
        assert_empty server.calls
      end
    end
  end

  def test_update_needs_at_least_one_field_before_the_api_call
    with_server do |server|
      code, output, error = run_cli(["fulfillment-reports", "update", "20"], api_env(server))

      assert_equal 2, code
      assert_empty output
      assert_includes error, "fulfillment-reports update needs at least one field"
      assert_empty server.calls
    end
  end

  def test_update_rejects_empty_values_before_the_api_call
    {
      "--ttn="             => "--ttn needs a value",
      "--shipping-method=" => "--shipping-method needs a value",
      "--quantity="        => "--quantity needs a value",
      "--comment="         => "--comment needs a value",
    }.each do |flag, message|
      assert_update_usage(["fulfillment-reports", "update", "20", flag], message)
    end
  end

  def test_update_rejects_invalid_quantities_before_the_api_call
    ["0", "-1", "abc", "1.5"].each do |value|
      assert_update_usage(
        ["fulfillment-reports", "update", "20", "--quantity=#{value}"],
        "--quantity needs a positive number",
      )
    end

    assert_update_usage(
      ["fulfillment-reports", "update", "20", "--quantity=100001"],
      "--quantity must be at most 100000",
    )
  end

  def test_update_accepts_quantity_bounds
    ["1", "100000"].each do |value|
      with_server do |server|
        code, _output, error = run_cli(
          ["fulfillment-reports", "update", "20", "--quantity=#{value}"],
          api_env(server),
        )

        assert_equal 0, code, value
        assert_empty error, value
        body = JSON.parse(server.calls.last.body.not_nil!)
        assert_equal ["quantity_sent"], body.as_h.keys, value
        assert_equal value.to_i, body["quantity_sent"].as_i, value
      end
    end
  end

  def test_update_rejects_a_comment_longer_than_2000_characters_before_the_api_call
    comment = "a" * 2001

    assert_update_usage(
      ["fulfillment-reports", "update", "20", "--comment=#{comment}"],
      "--comment is too long (maximum 2000 characters)",
    )
  end

  def test_update_accepts_a_2000_character_comment
    with_server do |server|
      comment = "a" * 2000

      code, _output, error = run_cli(
        ["fulfillment-reports", "update", "20", "--comment=#{comment}"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      body = JSON.parse(server.calls.last.body.not_nil!)
      assert_equal ["fulfillment_request_comment"], body.as_h.keys
      assert_equal comment, body["fulfillment_request_comment"].as_s
    end
  end

  def test_update_rejects_invalid_ttns_before_the_api_call
    ["bad!", "abc#def"].each do |value|
      assert_update_usage(
        ["fulfillment-reports", "update", "20", "--ttn=#{value}"],
        "--ttn is not valid",
      )
    end
  end

  def test_update_accepts_valid_ttn_values
    [
      "20450000000001",
      "ABCabc123",
      "Чрахатик",
      "Chrachatik, Ukraine",
      "a_b+c(d)@e,f. 1-2",
    ].each do |value|
      with_server do |server|
        code, _output, error = run_cli(
          ["fulfillment-reports", "update", "20", "--ttn=#{value}", "--shipping-method=personal"],
          api_env(server),
        )

        assert_equal 0, code, value
        assert_empty error, value
        body = JSON.parse(server.calls.last.body.not_nil!)
        assert_equal value, body["ttn"].as_s, value
      end
    end
  end

  def test_update_rejects_invalid_shipping_methods_before_the_api_call
    ["pickup", "shipping", "NP"].each do |value|
      assert_update_usage(
        ["fulfillment-reports", "update", "20", "--shipping-method=#{value}"],
        "--shipping-method must be one of unknown, np, datn, personal, meest, ukrposhta, globalpost, dhl, dpd, fedex, ups, in_post",
      )
    end
  end

  def test_update_accepts_every_shipping_method
    [
      "unknown", "np", "datn", "personal", "meest", "ukrposhta",
      "globalpost", "dhl", "dpd", "fedex", "ups", "in_post",
    ].each do |value|
      with_server do |server|
        code, _output, error = run_cli(
          ["fulfillment-reports", "update", "20", "--shipping-method=#{value}"],
          api_env(server),
        )

        assert_equal 0, code, value
        assert_empty error, value
        body = JSON.parse(server.calls.last.body.not_nil!)
        assert_equal ["shipping_method"], body.as_h.keys, value
        assert_equal value, body["shipping_method"].as_s, value
      end
    end
  end

  def test_update_rejects_old_long_flags_as_unknown_flags_before_the_api_call
    [
      ["--quantity-sent=5"],
      ["--fulfillment-request-comment=test"],
      ["--shipping=np"],
    ].each do |flags|
      with_server do |server|
        code, output, error = run_cli(
          ["fulfillment-reports", "update", "20"] + flags,
          api_env(server),
        )

        assert_equal 2, code, flags.join(" ")
        assert_empty output, flags.join(" ")
        assert_includes error, "unknown flag", flags.join(" ")
        assert_empty server.calls, flags.join(" ")
      end
    end
  end

  def test_update_sends_each_flag_with_its_api_name_and_json_type
    cases = [
      {["--ttn=20450000000001"], "ttn", %("20450000000001")},
      {["--shipping-method=datn"], "shipping_method", %("datn")},
      {["--quantity=5"], "quantity_sent", "5"},
      {["--comment=Looks good"], "fulfillment_request_comment", %("Looks good")},
    ]
    cases.each do |flags, field, expected_json|
      with_server do |server|
        code, _output, error = run_cli(
          ["fulfillment-reports", "update", "20"] + flags,
          api_env(server),
        )

        assert_equal 0, code, flags.join(" ")
        assert_empty error, flags.join(" ")
        assert_equal 1, server.calls.size, flags.join(" ")

        call = server.calls.last
        assert_equal "PUT", call.method, flags.join(" ")
        assert_equal "/api/fulfillment_reports/20", call.path, flags.join(" ")
        body = JSON.parse(call.body.not_nil!)
        assert_equal [field], body.as_h.keys, flags.join(" ")
        assert_equal expected_json, body[field].to_json, flags.join(" ")
      end
    end
  end

  def test_update_sends_all_provided_flags_in_one_put
    with_server do |server|
      code, _output, error = run_cli(
        [
          "fulfillment-reports", "update", "20",
          "--ttn=20450000000001",
          "--shipping-method=np",
          "--quantity=5",
          "--comment=Looks good",
        ],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal 1, server.calls.size
      call = server.calls.last
      assert_equal "PUT", call.method
      assert_equal "/api/fulfillment_reports/20", call.path
      assert_equal "Bearer #{server.access_token}", call.headers["Authorization"]?
      body = JSON.parse(call.body.not_nil!)
      assert_equal %w[fulfillment_request_comment quantity_sent shipping_method ttn], body.as_h.keys.sort!
      assert_equal "20450000000001", body["ttn"].as_s
      assert_equal "np", body["shipping_method"].as_s
      assert_equal 5, body["quantity_sent"].as_i
      assert_equal "Looks good", body["fulfillment_request_comment"].as_s
    end
  end

  def test_update_writes_the_updated_fulfillment_report_in_text
    with_server do |server|
      code, output, error = run_cli(
        [
          "fulfillment-reports", "update", "20",
          "--ttn=20450000000001",
          "--shipping-method=np",
          "--quantity=5",
          "--comment=Looks good",
        ],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error

      rows = {} of String => String
      output.each_line do |line|
        parts = line.strip.split(/\s+/, 2)
        rows[parts[0]] = parts[1]? || ""
      end

      %w[
        id request quantity_sent ttn ttn_status shipping_method
        fulfillment_request_comment created_at
      ].each do |field|
        assert rows.has_key?(field), "the text output is missing #{field}:\n#{output}"
      end

      assert_equal "20", rows["id"]
      assert_equal "5", rows["quantity_sent"]
      assert_equal "20450000000001", rows["ttn"]
      assert_equal "untracked", rows["ttn_status"]
      assert_equal "np", rows["shipping_method"]
      assert_equal "Looks good", rows["fulfillment_request_comment"]
    end
  end

  def test_update_in_json_writes_the_updated_fulfillment_report_as_a_record
    with_server do |server|
      code, output, error = run_cli(
        [
          "fulfillment-reports", "update", "20",
          "--ttn=20450000000001",
          "--shipping-method=np",
          "--quantity=5",
          "--comment=Looks good",
          "--format=json",
        ],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      parsed = JSON.parse(output)

      %w[
        id request quantity_sent ttn ttn_status shipping_method
        fulfillment_request_comment created_at
      ].each do |field|
        assert parsed.as_h.has_key?(field), "the JSON output is missing #{field}:\n#{output}"
      end

      assert_equal "20", parsed["id"].as_s
      assert_equal %({"id":1}), parsed["request"].as_s
      assert_equal "5", parsed["quantity_sent"].as_s
      assert_equal "20450000000001", parsed["ttn"].as_s
      assert_equal "untracked", parsed["ttn_status"].as_s
      assert_equal "np", parsed["shipping_method"].as_s
      assert_equal "Looks good", parsed["fulfillment_request_comment"].as_s
      assert_equal "2026-11-30T12:00:00Z", parsed["created_at"].as_s
    end
  end

  def test_update_in_markdown_writes_the_updated_fulfillment_report_as_a_table
    with_server do |server|
      code, output, error = run_cli(
        [
          "fulfillment-reports", "update", "20",
          "--ttn=20450000000001",
          "--shipping-method=np",
          "--quantity=5",
          "--comment=Looks good",
          "--format=markdown",
        ],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      lines = output.chomp.split("\n")
      assert_equal 3, lines.size

      header = lines[0].split('|').map(&.strip).reject(&.empty?)
      %w[
        id request quantity_sent ttn ttn_status shipping_method
        fulfillment_request_comment created_at
      ].each do |field|
        assert_includes header, field
      end
      assert_includes lines[1], "---:"
      assert_includes lines[2], "20"
      assert_includes lines[2], "20450000000001"
      assert_includes lines[2], "np"
      assert_includes lines[2], "Looks good"
    end
  end

  def test_update_maps_server_field_errors_to_flags
    body = <<-JSON
      {"success":false,"error":{"fields":{"ttn":[{"code":"invalid","message":"is not valid"}],"shipping_method":[{"code":"values","message":"does not have a valid value"}],"quantity_sent":[{"code":"invalid","message":"is not a number"}],"fulfillment_request_comment":[{"code":"invalid","message":"is not valid"}]}}}
      JSON
    with_json_stub(body, HTTP::Status::UNPROCESSABLE_ENTITY) do |url|
      env = {"DRAR_API_URL" => url, "DRAR_ACCESS_TOKEN" => "some-token"}
      code, output, error = run_cli(
        [
          "fulfillment-reports", "update", "20",
          "--ttn=20450000000001",
          "--shipping-method=np",
          "--quantity=5",
          "--comment=Looks good",
        ],
        env,
      )

      assert_equal 1, code
      assert_empty output
      assert_equal(
        "drarctl: fulfillment-reports update: the server rejected these values\n" \
        "* --ttn=20450000000001: is not valid\n" \
        "* --shipping-method=np: does not have a valid value\n" \
        "* --quantity=5 (quantity_sent): is not a number\n" \
        "* --comment=Looks good (fulfillment_request_comment): is not valid\n",
        error,
      )
    end
  end

  def test_update_of_an_unknown_fulfillment_report_is_a_failure
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-reports", "update", "999", "--ttn=20450000000001"],
        api_env(server),
      )

      assert_equal 1, code
      assert_empty output
      assert_match "unknown record", error
      assert_equal "/api/fulfillment_reports/999", server.calls.last.path
    end
  end

  def test_update_without_credentials_exits_four_without_calling_the_api
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-reports", "update", "20", "--ttn=20450000000001"],
        signed_out_env(server),
      )

      assert_equal 4, code
      assert_empty output
      assert_match "not signed in", error
      assert_empty server.calls
    end
  end

  def test_update_with_a_refused_token_exits_four
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-reports", "update", "20", "--ttn=20450000000001"],
        api_env(server, "not-the-token"),
      )

      assert_equal 4, code
      assert_empty output
      assert_match "refused the credentials", error
      assert_includes error, server.api_url
      assert_equal 1, server.calls.size
      assert_equal "/api/fulfillment_reports/20", server.calls.last.path
    end
  end

  def test_update_help_names_the_usage_summary_flags_and_examples
    code, output, error = run_cli(["fulfillment-reports", "update", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "Usage: drarctl fulfillment-reports update <id> [flags]"
    assert_includes output, "Update a fulfillment report"
    [
      "--ttn=TEXT",
      "--shipping-method=METHOD",
      "--quantity=N",
      "--comment=TEXT",
    ].each do |flag|
      assert_includes output, flag
    end
    [
      "--quantity-sent",
      "--fulfillment-request-comment",
    ].each do |old_flag|
      refute_includes output, old_flag
    end
    refute_match /--shipping(?:=|\s|$)/, output
    assert_includes output, "\nEXAMPLES\n"
    examples = output.lines.select { |line| line.starts_with?("  $ drarctl fulfillment-reports update ") }
    refute_empty examples, "expected an example for fulfillment-reports update:\n#{output}"
  end

  def test_the_resource_help_lists_update
    code, output, error = run_cli(["fulfillment-reports", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "update:"
    assert_includes output, "Update a fulfillment report"
  end
end
