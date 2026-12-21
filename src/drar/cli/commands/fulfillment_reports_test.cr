require "json"
require "minitest/autorun"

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

  def test_list_asks_for_the_page_it_was_given
    with_server do |server|
      code, _output, _error = run_cli(
        ["fulfillment-reports", "list", "--page=2", "--limit=10"],
        api_env(server),
      )

      assert_equal 0, code
      assert_equal "page=2&per_page=10", server.calls.last.query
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
    assert_includes output, "Usage: drarctl fulfillment-reports get <argument> [flags]"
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
      assert_match "404 Not Found", error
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
end
