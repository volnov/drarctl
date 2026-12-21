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

  private def get_json_for_request(request : String, id : Int32 = 14) : {Int32, String, String, JSON::Any}
    with_server do |server|
      server.fulfillment_request_records.clear
      server.fulfillment_request_records << JSON.parse(
        %({"id": #{id}, "state": "approved", "request": #{request}, "reserved": 4, "printed": 2, "shipped": 1, "created_at": "2026-11-30T10:00:00Z", "updated_at": "2026-11-30T10:00:00Z"}),
      )

      code, output, error = run_cli(
        ["fulfillment-requests", "get", id.to_s, "--format=json"],
        api_env(server),
      )
      parsed = output.empty? ? JSON.parse("{}") : JSON.parse(output)

      {code, output, error, parsed}
    end
  end

  def test_list_writes_one_aligned_row_per_fulfillment_request
    with_server do |server|
      code, output, error = run_cli(["fulfillment-requests", "list"], api_env(server))

      expected = <<-TEXT
        Showing 1 of 1 fulfillment-requests
        ID  STATE     REQUEST  PRODUCT     RESERVED  PRINTED  SHIPPED  CREATED_AT            UPDATED_AT
        --  --------  -------  ----------  --------  -------  -------  --------------------  --------------------
        10  approved  1        Tourniquet         4        2        1  2026-11-30T10:00:00Z  2026-11-30T10:00:00Z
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
      assert_equal "Showing 1 of 1 fulfillment-requests", output.lines.first
      refute_includes output, "page "
      refute_match /^page \d+ of \d+/, output
      assert_empty error
    end
  end

  def test_list_asks_for_the_page_it_was_given
    with_server do |server|
      code, _output, _error = run_cli(
        ["fulfillment-requests", "list", "--page=1", "--limit=5"],
        api_env(server),
      )

      assert_equal 0, code
      assert_equal "page=1&per_page=5", server.calls.last.query
    end
  end

  def test_list_asks_for_the_first_page_by_default
    with_server do |server|
      run_cli(["fulfillment-requests", "list"], api_env(server))

      assert_equal "page=1&per_page=30", server.calls.last.query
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

      expected = <<-MARKDOWN
        | id  | state    | request | product    | reserved | printed | shipped | created_at           | updated_at           |
        | --- | -------- | ------- | ---------- | -------: | ------: | ------: | -------------------- | -------------------- |
        | 10  | approved | 1       | Tourniquet |        4 |       2 |       1 | 2026-11-30T10:00:00Z | 2026-11-30T10:00:00Z |
        MARKDOWN

      assert_equal 0, code
      assert_equal "#{expected}\n", output
    end
  end

  def test_list_with_no_records_says_so
    with_server do |server|
      server.fulfillment_request_records.clear

      code, output, error = run_cli(["fulfillment-requests", "list"], api_env(server))

      assert_equal 0, code
      assert_equal "Showing 0 of 0 fulfillment-requests\nNo records.\n", output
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
      assert_includes output, "11  approved  2                        4        2        1  2026-11-30T10:00:00Z"
    end
  end

  def test_list_right_aligns_only_the_numeric_columns
    with_server do |server|
      server.fulfillment_request_records.clear
      server.fulfillment_request_records << JSON.parse(%({"id": 7, "state": "approved", "request": {"id": 9}, "reserved": 12345, "printed": 7, "shipped": 8, "created_at": "2026-11-30T10:00:00Z", "updated_at": "2026-11-30T10:00:00Z"}))

      code, output, error = run_cli(["fulfillment-requests", "list"], api_env(server))

      expected = <<-TEXT
        Showing 1 of 1 fulfillment-requests
        ID  STATE     REQUEST  PRODUCT  RESERVED  PRINTED  SHIPPED  CREATED_AT            UPDATED_AT
        --  --------  -------  -------  --------  -------  -------  --------------------  --------------------
        7   approved  9                    12345        7        8  2026-11-30T10:00:00Z  2026-11-30T10:00:00Z
        TEXT

      assert_equal 0, code
      assert_equal "#{expected}\n", output
      assert_empty error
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

  def test_get_writes_curated_fields_of_one_fulfillment_request
    with_server do |server|
      code, output, error = run_cli(["fulfillment-requests", "get", "10"], api_env(server))

      expected = <<-TEXT
        id          10
        state       approved
        request     1
        product     Tourniquet
        variant     MEGA (Тип: Стандарт)
        reserved    4
        printed     2
        shipped     1
        created_at  2026-11-30T10:00:00Z
        updated_at  2026-11-30T10:00:00Z
        TEXT

      assert_equal 0, code
      assert_equal "#{expected}\n", output
      assert_empty error
      assert_equal "/api/fulfillment_requests/10", server.calls.last.path
    end
  end

  def test_get_text_hides_raw_request_json_and_unrelated_fields
    with_server do |server|
      server.fulfillment_request_records.clear
      server.fulfillment_request_records << JSON.parse(%({"id": 13, "state": "approved", "request": {"id": 4, "product": {"name_uk": "Tourniquet"}, "internal": "nested-secret"}, "reserved": 4, "printed": 2, "shipped": 1, "created_at": "2026-11-30T10:00:00Z", "updated_at": "2026-11-30T10:00:00Z", "unrelated": "top-level-secret"}))

      code, output, error = run_cli(["fulfillment-requests", "get", "13"], api_env(server))

      assert_equal 0, code
      assert_empty error
      refute_includes output, %({"id":)
      refute_includes output, "nested-secret"
      refute_includes output, "unrelated"
      refute_includes output, "top-level-secret"
    end
  end

  def test_get_in_json_is_one_curated_object
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-requests", "get", "10", "--format=json"],
        api_env(server),
      )
      parsed = JSON.parse(output)
      expected = {
        "id"         => "10",
        "state"      => "approved",
        "request"    => "1",
        "product"    => "Tourniquet",
        "variant"    => "MEGA (Тип: Стандарт)",
        "reserved"   => "4",
        "printed"    => "2",
        "shipped"    => "1",
        "created_at" => "2026-11-30T10:00:00Z",
        "updated_at" => "2026-11-30T10:00:00Z",
      }

      assert_equal 0, code
      assert_empty error
      assert_equal expected.keys, parsed.as_h.keys
      expected.each do |name, value|
        assert_equal value, parsed[name].as_s
      end
    end
  end

  def test_get_in_markdown_is_a_table_of_curated_fields
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-requests", "get", "10", "--format=markdown"],
        api_env(server),
      )
      lines = output.chomp.split("\n")

      assert_equal 0, code
      assert_empty error
      assert_equal 3, lines.size
      assert_equal "| id  | state    | request | product    | variant              | reserved | printed | shipped | created_at           | updated_at           |", lines[0]
      assert_equal "| --- | -------- | ------- | ---------- | -------------------- | -------: | ------: | ------: | -------------------- | -------------------- |", lines[1]
      assert_equal "| 10  | approved | 1       | Tourniquet | MEGA (Тип: Стандарт) |        4 |       2 |       1 | 2026-11-30T10:00:00Z | 2026-11-30T10:00:00Z |", lines[2]
    end
  end

  def test_get_with_missing_variant_product_name_and_updated_at_renders_safely
    with_server do |server|
      server.fulfillment_request_records.clear
      server.fulfillment_request_records << JSON.parse(%({"id": 11, "state": "approved", "request": {"id": 2, "product": {"name": "Patch"}}, "reserved": 5, "printed": 3, "shipped": 0, "created_at": "2026-11-30T11:00:00Z"}))

      code, output, error = run_cli(["fulfillment-requests", "get", "11"], api_env(server))
      expected = [
        "id          11",
        "state       approved",
        "request     2",
        "product     Patch",
        "reserved    5",
        "printed     3",
        "shipped     0",
        "created_at  2026-11-30T11:00:00Z",
        "updated_at  ",
      ].join("\n") + "\n"

      assert_equal 0, code
      assert_equal expected, output
      assert_empty error
    end
  end

  def test_get_variant_falls_back_to_sku_and_slug_without_options
    with_server do |server|
      server.fulfillment_request_records.clear
      server.fulfillment_request_records << JSON.parse(%({"id": 12, "state": "approved", "request": {"id": 3, "product": {"name_uk": "Tourniquet"}, "product_variant": {"sku": "MEGA", "slug": "Standard"}}, "reserved": 4, "printed": 2, "shipped": 1, "created_at": "2026-11-30T10:00:00Z", "updated_at": "2026-11-30T10:00:00Z"}))

      code, output, error = run_cli(
        ["fulfillment-requests", "get", "12", "--format=json"],
        api_env(server),
      )
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert_equal "MEGA (Standard)", parsed["variant"].as_s
    end
  end

  def test_get_product_ignores_non_scalar_name_uk_and_falls_back_to_name
    [
      %({"name_uk": {"uk": "Leak"}, "name": "Patch"}),
      %({"name_uk": ["Leak"], "name": "Patch"}),
    ].each do |product|
      code, output, error, parsed = get_json_for_request(%({"id": 5, "product": #{product}}))

      assert_equal 0, code
      assert_empty error
      assert_equal "Patch", parsed["product"].as_s
      refute_includes output, "Leak"
    end
  end

  def test_get_product_empty_name_uk_falls_back_to_name
    code, _output, error, parsed = get_json_for_request(%({"id": 5, "product": {"name_uk": "", "name": "Patch"}}))

    assert_equal 0, code
    assert_empty error
    assert_equal "Patch", parsed["product"].as_s
  end

  def test_get_product_falls_back_past_blank_or_non_scalar_names_to_name_en
    [
      %({"name_uk": "", "name": "", "name_en": "Patch"}),
      %({"name_uk": {"uk": "Leak"}, "name_en": "Patch"}),
      %({"name_uk": ["Leak"], "name_en": "Patch"}),
    ].each do |product|
      code, output, error, parsed = get_json_for_request(%({"id": 5, "product": #{product}}))

      assert_equal 0, code
      assert_empty error
      assert_equal "Patch", parsed["product"].as_s
      refute_includes output, "Leak"
    end
  end

  def test_get_variant_ignores_non_scalar_sku_and_uses_display_fallback
    cases = [
      { %({"sku": {"value": "Leak"}, "slug": "Standard"}), "Standard" },
      { %({"sku": ["Leak"], "name_uk": "Named"}), "Named" },
      { %({"sku": {"value": "Leak"}, "options": [{"variant": "Type", "value": "Standard"}]}), "Type: Standard" },
    ]

    cases.each do |product_variant, expected|
      code, output, error, parsed = get_json_for_request(%({"id": 5, "product": {"name_uk": "Tourniquet"}, "product_variant": #{product_variant}}))

      assert_equal 0, code
      assert_empty error
      assert_equal expected, parsed["variant"].as_s
      refute_includes output, "Leak"
    end
  end

  def test_get_variant_skips_non_object_option_entries
    product_variant = %({"options": ["not-an-object", {"variant_uk": "Тип", "value_uk": "Стандарт"}]})
    code, _output, error, parsed = get_json_for_request(%({"id": 5, "product": {"name_uk": "Tourniquet"}, "product_variant": #{product_variant}}))

    assert_equal 0, code
    assert_empty error
    assert_equal "Тип: Стандарт", parsed["variant"].as_s
  end

  def test_get_variant_ignores_non_scalar_option_label_and_value
    cases = [
      { %({"options": [{"variant_uk": {"label": "Leak"}, "variant": "Type", "value_uk": ["Leak"], "value": "Standard"}]}), "Type: Standard" },
      { %({"options": [{"variant_uk": {"label": "Leak"}, "variant_en": "Type", "value_uk": ["Leak"], "value_en": "Standard"}]}), "Type: Standard" },
    ]

    cases.each do |product_variant, expected|
      code, output, error, parsed = get_json_for_request(%({"id": 5, "product": {"name_uk": "Tourniquet"}, "product_variant": #{product_variant}}))

      assert_equal 0, code
      assert_empty error
      assert_equal expected, parsed["variant"].as_s
      refute_includes output, "Leak"
    end
  end

  def test_get_variant_uses_localized_variant_name_fallback
    [
      %({"name_uk": "Standard"}),
      %({"name": "Standard"}),
      %({"name_en": "Standard"}),
    ].each do |product_variant|
      code, _output, error, parsed = get_json_for_request(%({"id": 5, "product": {"name_uk": "Tourniquet"}, "product_variant": #{product_variant}}))

      assert_equal 0, code
      assert_empty error
      assert_equal "Standard", parsed["variant"].as_s
    end
  end

  def test_get_variant_ignores_non_scalar_variant_name_and_falls_back
    cases = [
      { %({"name_uk": {"uk": "Leak"}, "name": "Named"}), "Named" },
      { %({"name_uk": ["Leak"], "name_en": "Named"}), "Named" },
    ]

    cases.each do |product_variant, expected|
      code, output, error, parsed = get_json_for_request(%({"id": 5, "product": {"name_uk": "Tourniquet"}, "product_variant": #{product_variant}}))

      assert_equal 0, code
      assert_empty error
      assert_equal expected, parsed["variant"].as_s
      refute_includes output, "Leak"
    end
  end

  def test_get_variant_with_only_sku_is_the_sku
    code, _output, error, parsed = get_json_for_request(%({"id": 5, "product": {"name_uk": "Tourniquet"}, "product_variant": {"sku": "MEGA"}}))

    assert_equal 0, code
    assert_empty error
    assert_equal "MEGA", parsed["variant"].as_s
  end

  def test_get_variant_with_only_slug_is_the_slug
    code, _output, error, parsed = get_json_for_request(%({"id": 5, "product": {"name_uk": "Tourniquet"}, "product_variant": {"slug": "Standard"}}))

    assert_equal 0, code
    assert_empty error
    assert_equal "Standard", parsed["variant"].as_s
  end

  def test_get_variant_with_empty_or_non_array_options_falls_back
    cases = [
      { %({"sku": "MEGA", "slug": "Standard", "options": []}), "MEGA (Standard)" },
      { %({"sku": "MEGA", "slug": "Standard", "options": "not-an-array"}), "MEGA (Standard)" },
      { %({"sku": "MEGA", "slug": "Standard", "options": {"variant": "Type", "value": "Standard"}}), "MEGA (Standard)" },
      { %({"name_uk": "Named", "options": []}), "Named" },
      { %({"name_en": "Named", "options": "not-an-array"}), "Named" },
    ]

    cases.each do |product_variant, expected|
      code, _output, error, parsed = get_json_for_request(%({"id": 5, "product": {"name_uk": "Tourniquet"}, "product_variant": #{product_variant}}))

      assert_equal 0, code
      assert_empty error
      assert_equal expected, parsed["variant"].as_s
    end
  end

  def test_get_variant_is_blank_when_product_variant_is_malformed
    [
      %("Leak"),
      %(["Leak"]),
    ].each do |product_variant|
      code, output, error, parsed = get_json_for_request(%({"id": 5, "product": {"name_uk": "Tourniquet"}, "product_variant": #{product_variant}}))

      assert_equal 0, code
      assert_empty error
      refute_includes output, "Leak"
      refute parsed.as_h.has_key?("variant")
    end
  end

  def test_get_variant_option_localization_falls_back
    cases = [
      { %({"options": [{"variant_uk": "", "variant": "Type", "value_uk": "", "value": "Standard"}]}), "Type: Standard" },
      { %({"options": [{"variant": "Type", "value_uk": "", "value_en": "Standard"}]}), "Type: Standard" },
      { %({"options": [{"variant_en": "Type", "value_en": "Standard"}]}), "Type: Standard" },
    ]

    cases.each do |product_variant, expected|
      code, _output, error, parsed = get_json_for_request(%({"id": 5, "product": {"name_uk": "Tourniquet"}, "product_variant": #{product_variant}}))

      assert_equal 0, code
      assert_empty error
      assert_equal expected, parsed["variant"].as_s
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

  def test_get_refuses_an_id_that_is_not_a_positive_number_before_the_api_call
    ["0", "-1", "abc", "1.5", "2147483648"].each do |id|
      with_server do |server|
        code, output, error = run_cli(["fulfillment-requests", "get", "--", id], api_env(server))

        assert_equal 2, code
        assert_empty output
        assert_equal "drarctl: fulfillment-requests get id needs a positive number\n", error
        assert_empty server.calls
      end
    end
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
