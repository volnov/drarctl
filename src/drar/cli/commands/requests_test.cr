require "json"
require "minitest/autorun"
require "uri"

require "../../cli"
require "../test_helper"

# :nodoc:
class CLICommandsRequestsTest < Minitest::Test
  include Drar::CLI::TestHelper

  def no_env : Hash(String, String)
    Hash(String, String).new
  end

  # The parameters of the last API call, decoded.
  private def query(server : Drar::Fake::Server) : URI::Params
    URI::Params.parse(server.calls.last.query || "")
  end

  def test_list_writes_one_aligned_row_per_request
    with_server do |server|
      code, output, error = run_cli(["requests", "list"], api_env(server))

      expected = <<-TEXT
        Showing 2 of 2 requests
        ID  TYPE   QUANTITY  PRODUCT     PROGRESS  DEADLINE_DATE  REGION  COUNTRY  CREATED_AT
        --  -----  --------  ----------  --------  -------------  ------  -------  --------------------
        1   print        10  Tourniquet                                            2026-11-30T10:00:00Z
        2   print         5  Patch                                                 2026-11-30T11:00:00Z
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
      assert_equal "Showing 2 of 2 requests", output.lines.first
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
      assert_includes error, %("Accept" => "application/json")
      assert_includes error, %("Authorization" => "Bearer [REDACTED]")
      authorization = error.lines.find(&.includes?("Authorization"))
      refute_nil authorization
      refute_includes authorization.not_nil!, server.access_token
      refute_includes error, server.access_token
      assert_equal 1, error.lines.count(&.includes?("Request method="))
      assert_equal 1, error.lines.count(&.includes?("Response status="))
      refute_includes error, "TRACE - > "
      refute_includes error, "TRACE - < "
    end
  end

  def test_verbose_redacts_a_set_cookie_response_header
    with_server do |server|
      server.response_headers["Set-Cookie"] = "session=secret"

      code, _output, error = run_cli(["requests", "list", "--verbose"], api_env(server))

      assert_equal 0, code
      assert_includes error, %("Set-Cookie" => "[REDACTED]")
      refute_includes error, "session=secret"
    end
  end

  def test_verbose_redacts_every_sensitive_header_name
    {
      "Cookie"              => "cookie=secret",
      "Proxy-Authorization" => "Basic proxy-secret",
      "X-Api-Key"           => "api-key-secret",
      "X-Auth-Token"        => "auth-token-secret",
      "Api-Key"             => "legacy-api-key-secret",
      "x-API-key"           => "mixed-case-api-key-secret",
    }.each do |name, secret|
      with_server do |server|
        server.response_headers[name] = secret

        code, _output, error = run_cli(["requests", "list", "--verbose"], api_env(server))

        assert_equal 0, code, name
        assert_includes error, %("#{name}" => "[REDACTED]"), name
        refute_includes error, secret, name
      end
    end
  end

  def test_verbose_keeps_a_custom_non_sensitive_response_header_visible
    with_server do |server|
      server.response_headers["X-Trace-Id"] = "trace-123"

      code, _output, error = run_cli(["requests", "list", "--verbose"], api_env(server))

      assert_equal 0, code
      assert_includes error, %("X-Trace-Id" => "trace-123")
      refute_includes error, %("X-Trace-Id" => "[REDACTED]")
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

  def test_list_asks_for_the_first_page_with_a_limit
    with_server do |server|
      code, output, _error = run_cli(
        ["requests", "list", "--limit=1"],
        api_env(server),
      )

      assert_equal 0, code
      assert_equal "Showing 1 of 2 requests", output.lines.first
      assert_equal "page=1&per_page=1", server.calls.last.query
    end
  end

  def test_list_asks_for_the_first_page_by_default
    with_server do |server|
      run_cli(["requests", "list"], api_env(server))

      assert_equal "page=1&per_page=30", server.calls.last.query
    end
  end

  def test_list_in_json_is_an_array_with_no_page_footer
    with_server do |server|
      code, output, error = run_cli(["requests", "list", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert_equal 2, parsed.as_a.size
      assert_equal %w[id type quantity product progress deadline_date region country created_at], parsed[0].as_h.keys
      assert_equal "1", parsed[0]["id"].as_s
      assert_equal "print", parsed[0]["type"].as_s
      assert_equal "10", parsed[0]["quantity"].as_s
      assert_equal "Tourniquet", parsed[0]["product"].as_s
      assert_nil parsed[0]["progress"].as_s?
      assert_nil parsed[0]["deadline_date"].as_s?
      assert_nil parsed[0]["region"].as_s?
      assert_nil parsed[0]["country"].as_s?
      refute parsed[0].as_h.has_key?("print_specs")
      refute_includes output, "page "
    end
  end

  def test_list_in_markdown_is_a_table
    with_server do |server|
      code, output, _error = run_cli(["requests", "list", "--format=markdown"], api_env(server))

      expected = <<-MARKDOWN
        | id  | type  | quantity | product    | progress | deadline_date | region | country | created_at           |
        | --- | ----- | -------: | ---------- | -------- | ------------- | ------ | ------- | -------------------- |
        | 1   | print |       10 | Tourniquet |          |               |        |         | 2026-11-30T10:00:00Z |
        | 2   | print |        5 | Patch      |          |               |        |         | 2026-11-30T11:00:00Z |
        MARKDOWN

      assert_equal 0, code
      assert_equal "#{expected}\n", output
    end
  end

  def test_list_with_no_records_says_so
    with_server do |server|
      server.request_records.clear

      code, output, error = run_cli(["requests", "list"], api_env(server))

      assert_equal 0, code
      assert_equal "Showing 0 of 0 requests\nNo records.\n", output
      assert_empty error

      code, output, error = run_cli(["requests", "list", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_equal "[]\n", output
      assert_empty error

      code, output, error = run_cli(["requests", "list", "--format=markdown"], api_env(server))

      assert_equal 0, code
      assert_equal "", output
      assert_empty error
    end
  end

  def test_list_takes_no_arguments
    code, output, error = run_cli(["requests", "list", "1"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match "requests list takes no arguments", error
  end

  def test_list_forwards_a_region
    with_server do |server|
      code, _output, error = run_cli(["requests", "list", "--region=Харківська область"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Харківська область", query(server)["region"]?
    end
  end

  def test_list_forwards_several_regions_in_one_parameter
    with_server do |server|
      code, _output, error = run_cli(
        ["requests", "list", "--region=Київська область,Львівська область"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal ["Київська область,Львівська область"], query(server).fetch_all("region")
    end
  end

  def test_list_region_ignores_case_and_surrounding_space
    with_server do |server|
      code, _output, error = run_cli(["requests", "list", "--region=  харківська область  "], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Харківська область", query(server)["region"]?
    end
  end

  def test_list_forwards_a_short_oblast_name
    with_server do |server|
      code, _output, error = run_cli(["requests", "list", "--region=Харківська"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Харківська область", query(server)["region"]?
    end
  end

  def test_list_forwards_a_short_oblast_name_that_was_previously_unknown
    with_server do |server|
      code, _output, error = run_cli(["requests", "list", "--region=Одеська"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Одеська область", query(server)["region"]?
    end
  end

  def test_list_forwards_a_mixed_list_of_short_and_full_region_names
    with_server do |server|
      code, _output, error = run_cli(
        ["requests", "list", "--region=Київська,Львівська область"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal ["Київська область,Львівська область"], query(server).fetch_all("region")
    end
  end

  def test_list_region_ignores_case_and_surrounding_space_for_a_short_name
    with_server do |server|
      code, _output, error = run_cli(["requests", "list", "--region=  харківська  "], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Харківська область", query(server)["region"]?
    end
  end

  def test_list_refuses_an_unknown_region_after_a_known_one
    with_server do |server|
      code, output, error = run_cli(
        ["requests", "list", "--region=Київська область,Невідома"],
        api_env(server),
      )

      assert_equal 2, code
      assert_empty output
      assert_includes error, "--region has an unknown region: Невідома"
      assert_empty server.calls
    end
  end

  def test_list_region_ignores_case_for_ukrainian_letters
    with_server do |server|
      code, _output, error = run_cli(["requests", "list", "--region=івано-франківська область"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Івано-Франківська область", query(server)["region"]?
    end
  end

  def test_list_region_accepts_the_autonomous_republic_without_an_oblast_suffix
    with_server do |server|
      code, _output, error = run_cli(["requests", "list", "--region=автономна республіка крим"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Автономна Республіка Крим", query(server)["region"]?
    end
  end

  def test_list_refuses_an_unknown_region
    with_server do |server|
      code, output, error = run_cli(["requests", "list", "--region=Невідома"], api_env(server))

      assert_equal 2, code
      assert_empty output
      assert_includes error, "--region has an unknown region: Невідома"
      assert_empty server.calls
    end
  end

  def test_list_refuses_an_empty_region_in_the_list
    with_server do |server|
      code, output, error = run_cli(["requests", "list", "--region=Харківська область,"], api_env(server))

      assert_equal 2, code
      assert_empty output
      assert_includes error, "--region has an empty region name"
      assert_empty server.calls
    end
  end

  def test_list_refuses_an_empty_region_value
    with_server do |server|
      code, output, error = run_cli(["requests", "list", "--region="], api_env(server))

      assert_equal 2, code
      assert_empty output
      assert_includes error, "--region needs a value"
      assert_empty server.calls
    end
  end

  def test_list_keeps_a_fixed_field_order_even_when_values_are_missing
    with_server do |server|
      server.request_records.clear
      server.request_records << JSON.parse(%({"id": 30, "created_at": "2026-12-01T10:00:00Z"}))

      code, output, error = run_cli(["requests", "list", "--format=json"], api_env(server))
      parsed = JSON.parse(output).as_a.first

      assert_equal 0, code
      assert_empty error
      assert_equal %w[id type quantity product progress deadline_date region country created_at], parsed.as_h.keys
      assert_equal "30", parsed["id"].as_s
      assert_nil parsed["type"].as_s?
      assert_nil parsed["quantity"].as_s?
      assert_nil parsed["product"].as_s?
      assert_nil parsed["progress"].as_s?
      assert_nil parsed["deadline_date"].as_s?
      assert_nil parsed["region"].as_s?
      assert_nil parsed["country"].as_s?
      assert_equal "2026-12-01T10:00:00Z", parsed["created_at"].as_s

      code, output, error = run_cli(["requests", "list"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 1 of 1 requests", output.lines[0]
      assert_equal "ID  TYPE  QUANTITY  PRODUCT  PROGRESS  DEADLINE_DATE  REGION  COUNTRY  CREATED_AT", output.lines[1]
      assert output.lines[3].starts_with?("30  ")

      code, output, error = run_cli(["requests", "list", "--format=markdown"], api_env(server))
      headings = output.lines.first.split('|').map(&.strip).reject(&.empty?)

      assert_equal 0, code
      assert_empty error
      assert_equal %w[id type quantity product progress deadline_date region country created_at], headings
    end
  end

  def test_list_product_falls_back_through_localized_names
    cases = [
      { %({"name_uk": {"uk": "Leak"}, "name": "Patch"}), "Patch" },
      { %({"name_uk": ["Leak"], "name_en": "Gauze"}), "Gauze" },
      { %({"name_uk": "", "name": "", "name_en": "Bandage"}), "Bandage" },
      { %({"name_uk": "Джгут", "name": "Tourniquet"}), "Джгут" },
      { %({"name_uk": {"uk": "Leak"}}), nil },
    ]

    with_server do |server|
      server.request_records.clear
      cases.each { |pair| server.request_records << JSON.parse(%({"id": 50, "product": #{pair[0]}})) }

      code, output, error = run_cli(["requests", "list", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal cases.map { |pair| pair[1] }, JSON.parse(output).as_a.map(&.["product"].as_s?)

      code, output, error = run_cli(["requests", "list"], api_env(server))

      assert_equal 0, code
      assert_empty error
      refute_includes output, "Leak"
      refute_includes output, "{"
    end
  end

  def test_list_product_combines_the_name_and_variant
    cases = [
      { %({"product": {"name_uk": "Tourniquet"}, "product_variant": {"sku": "MEGA"}}), "Tourniquet\nMEGA" },
      { %({"product_variant": {"sku": "MEGA"}}), "MEGA" },
      { %({"product": {"name_uk": "Tourniquet"}}), "Tourniquet" },
      { %({}), nil },
    ]

    with_server do |server|
      server.request_records.clear
      cases.each { |pair| server.request_records << JSON.parse(pair[0]) }

      code, output, error = run_cli(["requests", "list", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal cases.map { |pair| pair[1] }, JSON.parse(output).as_a.map(&.["product"].as_s?)

      code, output, error = run_cli(["requests", "list", "--format=markdown"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "Tourniquet<br>MEGA"
    end
  end

  def test_list_product_variant_prefers_sku_and_slug
    cases = [
      { %({"sku": "MEGA", "slug": "Standard"}), "MEGA (Standard)" },
      { %({"sku": "MEGA"}), "MEGA" },
      { %({"slug": "Standard"}), "Standard" },
      { %({"sku": "MEGA", "slug": "", "options": [{"variant": "Type", "value": "Standard"}]}), "MEGA" },
      { %({"sku": "", "slug": "Standard", "options": [{"variant": "Type", "value": "Standard"}]}), "Standard" },
    ]

    with_server do |server|
      server.request_records.clear
      cases.each { |pair| server.request_records << JSON.parse(%({"product_variant": #{pair[0]}})) }

      code, output, error = run_cli(["requests", "list", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal cases.map { |pair| pair[1] }, JSON.parse(output).as_a.map(&.["product"].as_s?)
    end
  end

  def test_list_product_variant_falls_back_to_options_or_a_name
    cases = [
      { %({"options": [{"variant": "Type", "value": "Standard"}]}), "Type: Standard" },
      { %({"options": [{"variant_uk": "Тип", "value_uk": "Стандарт"}]}), "Тип: Стандарт" },
      { %({"options": [{"value": "Only-value"}]}), "Only-value" },
      { %({"options": [{"variant": "Only-label"}]}), "Only-label" },
      { %({"name_en": "Named"}), "Named" },
      { %({"name_uk": "Джгут", "name": "Tourniquet", "name_en": "Tourniquet"}), "Джгут" },
    ]

    with_server do |server|
      server.request_records.clear
      cases.each { |pair| server.request_records << JSON.parse(%({"product_variant": #{pair[0]}})) }

      code, output, error = run_cli(["requests", "list", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal cases.map { |pair| pair[1] }, JSON.parse(output).as_a.map(&.["product"].as_s?)
    end
  end

  def test_list_product_ignores_malformed_and_non_scalar_fields
    cases = [
      { %({"product": {"name_uk": {"uk": "Leak"}}, "product_variant": {"sku": {"value": "Leak"}, "options": ["not-an-object", {"variant_uk": {"x": 1}, "variant": "Type", "value_uk": ["Leak"], "value": "Standard"}]}}), "Type: Standard" },
      { %({"product": "Leak"}), nil },
      { %({"product": ["Leak"]}), nil },
      { %({"product_variant": "Leak"}), nil },
      { %({"product_variant": ["Leak"]}), nil },
      { %({"product_variant": {"options": "not-an-array", "slug": "Standard"}}), "Standard" },
      { %({"product_variant": {"options": [{"variant": {"x": 1}, "value": ["Leak"]}]}}), nil },
    ]

    with_server do |server|
      server.request_records.clear
      cases.each { |pair| server.request_records << JSON.parse(pair[0]) }

      code, output, error = run_cli(["requests", "list", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal cases.map { |pair| pair[1] }, JSON.parse(output).as_a.map(&.["product"].as_s?)

      code, output, error = run_cli(["requests", "list"], api_env(server))

      assert_equal 0, code
      assert_empty error
      refute_includes output, "Leak"
      refute_includes output, "{"
      refute_includes output, "["

      code, output, error = run_cli(["requests", "list", "--format=markdown"], api_env(server))

      assert_equal 0, code
      assert_empty error
      refute_includes output, "Leak"
      refute_includes output, "{"
      refute_includes output, "["
    end
  end

  def test_list_text_puts_the_variant_under_the_product_name
    with_server do |server|
      server.request_records.clear
      server.request_records << JSON.parse(%({"id": 1, "type": "print", "quantity": 5, "product": {"name_uk": "Tourniquet"}, "product_variant": {"sku": "MEGA"}, "created_at": "2026-11-30T10:00:00Z"}))

      code, output, error = run_cli(["requests", "list"], api_env(server))

      expected = [
        "Showing 1 of 1 requests",
        "ID  TYPE   QUANTITY  PRODUCT     PROGRESS  DEADLINE_DATE  REGION  COUNTRY  CREATED_AT",
        "--  -----  --------  ----------  --------  -------------  ------  -------  --------------------",
        "1   print         5  Tourniquet                                            2026-11-30T10:00:00Z",
        "                     MEGA",
      ].join("\n")

      assert_equal 0, code
      assert_empty error
      assert_equal "#{expected}\n", output
    end
  end

  def test_list_progress_joins_reserved_printed_and_shipped
    cases = [
      { %({"reserved": 4, "printed": 2, "shipped": 1}), "4 / 2 / 1" },
      { %({"reserved": 4, "shipped": 1}), "4 / 0 / 1" },
      { %({"shipped": 1}), "0 / 0 / 1" },
      { %({"reserved": 4}), "4 / 0 / 0" },
      { %({"reserved": 4, "printed": 2}), "4 / 2 / 0" },
      { %({"reserved": {"count": 4}, "printed": 2}), "0 / 2 / 0" },
    ]

    with_server do |server|
      server.request_records.clear
      cases.each { |pair| server.request_records << JSON.parse(pair[0]) }

      code, output, error = run_cli(["requests", "list", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal cases.map { |pair| pair[1] }, JSON.parse(output).as_a.map(&.["progress"].as_s?)

      code, output, error = run_cli(["requests", "list"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "4 / 2 / 1"

      code, output, error = run_cli(["requests", "list", "--format=markdown"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "4 / 2 / 1"
    end
  end

  def test_list_progress_is_blank_when_no_count_is_given
    with_server do |server|
      server.request_records.clear
      server.request_records << JSON.parse(%({"id": 80}))

      code, output, error = run_cli(["requests", "list", "--format=json"], api_env(server))
      parsed = JSON.parse(output).as_a.first

      assert_equal 0, code
      assert_empty error
      assert_nil parsed["progress"].as_s?

      code, output, error = run_cli(["requests", "list"], api_env(server))

      assert_equal 0, code
      assert_empty error
      refute_includes output, " / "

      code, output, error = run_cli(["requests", "list", "--format=markdown"], api_env(server))

      assert_equal 0, code
      assert_empty error
      refute_includes output, " / "
    end
  end

  def test_print_specs_leave_the_list_but_stay_in_get
    with_server do |server|
      code, output, error = run_cli(["requests", "list", "--format=json"], api_env(server))
      parsed = JSON.parse(output).as_a.first

      assert_equal 0, code
      assert_empty error
      refute parsed.as_h.has_key?("print_specs")

      code, output, error = run_cli(["requests", "list"], api_env(server))

      assert_equal 0, code
      assert_empty error
      refute_includes output, "PRINT_SPECS"
      refute_includes output, "Tourniquet x 4"

      code, output, error = run_cli(["requests", "list", "--format=markdown"], api_env(server))

      assert_equal 0, code
      assert_empty error
      refute_includes output, "print_specs"
      refute_includes output, "Tourniquet x 4"

      code, output, error = run_cli(["requests", "get", "1"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "print_specs"
      assert_includes output, "  - name: Tourniquet"

      code, output, error = run_cli(["requests", "get", "1", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert_equal ["Tourniquet x 4", "Patch x 6"], parsed["print_specs"].as_a.map(&.as_s)
    end
  end

  def test_list_ignores_print_specs_even_when_malformed
    with_server do |server|
      server.request_records.clear
      server.request_records << JSON.parse(%({"id": 61, "product_print_specs": ["not-a-spec", {"id": 103, "quantity": 2}, {"name_uk": {"x": 1}, "quantity": 4}, {"name": "", "name_uk": "Gauze", "quantity": 2}, {"quantity": 9}]}))
      server.request_records << JSON.parse(%({"id": 62, "product_print_specs": null}))
      server.request_records << JSON.parse(%({"id": 63, "product_print_specs": "nope"}))
      server.request_records << JSON.parse(%({"id": 64, "product_print_specs": {}}))
      server.request_records << JSON.parse(%({"id": 65, "product_print_specs": []}))

      code, output, error = run_cli(["requests", "list", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_empty error
      JSON.parse(output).as_a.each do |record|
        refute record.as_h.has_key?("print_specs")
      end

      code, output, error = run_cli(["requests", "list"], api_env(server))

      assert_equal 0, code
      assert_empty error
      refute_includes output, "not-a-spec"
      refute_includes output, "nope"
      refute_includes output, "{"

      code, output, error = run_cli(["requests", "list", "--format=markdown"], api_env(server))

      assert_equal 0, code
      assert_empty error
      refute_includes output, "not-a-spec"
      refute_includes output, "nope"
      refute_includes output, "{"
    end
  end

  def test_list_deadline_region_and_country_are_scalars
    with_server do |server|
      server.request_records.clear
      server.request_records << JSON.parse(%({"id": 70, "deadline_date": "2026-12-25T22:00:00Z", "location": {"region": "Київська область"}, "country": "ua"}))

      code, output, error = run_cli(["requests", "list", "--format=json"], api_env(server))
      parsed = JSON.parse(output).as_a.first

      assert_equal 0, code
      assert_empty error
      assert_equal "2026-12-25T22:00:00Z", parsed["deadline_date"].as_s
      assert_equal "Київська область", parsed["region"].as_s
      assert_equal "ua", parsed["country"].as_s

      code, output, error = run_cli(["requests", "list"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "2026-12-25T22:00:00Z"
      assert_includes output, "Київська область"
      assert output.lines[3].rstrip.ends_with?("ua")

      code, output, error = run_cli(["requests", "list", "--format=markdown"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "2026-12-25T22:00:00Z"
      assert_includes output, "Київська область"
      assert_includes output, "| ua "
    end
  end

  def test_list_deadline_region_and_country_ignore_containers
    with_server do |server|
      server.request_records.clear
      server.request_records << JSON.parse(%({"id": 71, "deadline_date": {"date": "Leak"}, "location": {"region": ["Leak"]}, "country": {"code": "Leak"}}))
      server.request_records << JSON.parse(%({"id": 72, "deadline_date": ["Leak"], "location": "not-an-object", "country": ["Leak"]}))
      server.request_records << JSON.parse(%({"id": 73, "location": {"region": {"name": "Leak"}}}))

      code, output, error = run_cli(["requests", "list", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_empty error
      JSON.parse(output).as_a.each do |record|
        assert_nil record["deadline_date"].as_s?
        assert_nil record["region"].as_s?
        assert_nil record["country"].as_s?
      end

      code, output, error = run_cli(["requests", "list"], api_env(server))

      assert_equal 0, code
      assert_empty error
      refute_includes output, "Leak"
      refute_includes output, "{"

      code, output, error = run_cli(["requests", "list", "--format=markdown"], api_env(server))

      assert_equal 0, code
      assert_empty error
      refute_includes output, "Leak"
      refute_includes output, "{"
    end
  end

  def test_list_wide_values_expand_columns_and_keep_later_columns_aligned
    with_server do |server|
      server.request_records.clear
      server.request_records << JSON.parse(%({"id": 81, "product": {"name_uk": "A very wide product name"}, "quantity": 5, "country": "UA-MARK", "created_at": "2026-12-01T00:00:00Z"}))
      server.request_records << JSON.parse(%({"id": 82, "product": {"name_uk": "X"}, "quantity": 100, "country": "PL-MARK", "created_at": "2026-12-01T00:00:00Z"}))

      code, output, error = run_cli(["requests", "list"], api_env(server))
      lines = output.lines

      assert_equal 0, code
      assert_empty error
      assert_equal 5, lines.size
      assert_equal "Showing 2 of 2 requests", lines[0]
      assert_includes lines[3], "A very wide product name"
      assert_equal lines[3].index("UA-MARK"), lines[4].index("PL-MARK")

      code, output, error = run_cli(["requests", "list", "--format=markdown"], api_env(server))
      lines = output.lines

      assert_equal 0, code
      assert_empty error
      assert_equal 4, lines.size
      assert_includes lines[2], "A very wide product name"
      assert_equal lines[2].index("UA-MARK"), lines[3].index("PL-MARK")
    end
  end

  def test_list_right_aligns_quantity_with_varying_widths_and_missing_values
    with_server do |server|
      server.request_records.clear
      server.request_records << JSON.parse(%({"id": 91, "quantity": 5, "product": {"name_uk": "P-MARK"}}))
      server.request_records << JSON.parse(%({"id": 92, "quantity": 100, "product": {"name_uk": "P-MARK"}}))
      server.request_records << JSON.parse(%({"id": 93, "product": {"name_uk": "P-MARK"}}))

      code, output, error = run_cli(["requests", "list"], api_env(server))
      lines = output.lines

      assert_equal 0, code
      assert_empty error
      indexes = lines[3..].map(&.index("P-MARK").not_nil!)
      assert_equal 1, indexes.uniq.size
      assert_equal ["       5", "     100", "        "], lines[3..].map_with_index { |line, index| line[(indexes[index] - 10)...(indexes[index] - 2)] }

      code, output, error = run_cli(["requests", "list", "--format=markdown"], api_env(server))
      lines = output.lines

      assert_equal 0, code
      assert_empty error
      assert_includes lines[1], "-------:"
      indexes = lines[2..].map(&.index("P-MARK").not_nil!)
      assert_equal 1, indexes.uniq.size
      assert_equal ["       5", "     100", "        "], lines[2..].map_with_index { |line, index| line[(indexes[index] - 11)...(indexes[index] - 3)] }
    end
  end

  def test_get_help_names_the_resource_the_action_and_the_argument
    code, output, error = run_cli(["requests", "get", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "Usage: drarctl requests get <id> [flags]"
    assert_includes output, "Get one request"
  end

  def test_get_writes_every_field_of_one_request
    with_server do |server|
      code, output, error = run_cli(["requests", "get", "1"], api_env(server))

      expected = <<-TEXT
        id          1
        type        print
        state       confirmed
        quantity    10
        created_at  2026-11-30T10:00:00Z
        product
          name  Tourniquet
        print_specs
          - name: Tourniquet
            quantity: 4
            print_details:
          - name: Patch
            quantity: 6
            print_details:
        TEXT

      assert_equal 0, code
      assert_equal "#{expected}\n", output
      assert_empty error
      assert_equal "#{Drar::Client::REQUESTS_PATH}/1", server.calls.last.path
    end
  end

  def test_get_in_text_puts_country_inside_the_location_section
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 9, "type": "print", "state": "confirmed", "quantity": 1, "product": {"name_uk": "Tourniquet"}, "location": {"locality": "місто Харків", "region": "Харківська область"}, "country": "ua", "created_at": "2026-11-30T10:00:00Z"}))

      code, output, error = run_cli(["requests", "get", "9"], api_env(server))

      expected = <<-TEXT
        id          9
        type        print
        state       confirmed
        quantity    1
        created_at  2026-11-30T10:00:00Z
        product
          name  Tourniquet
        location
          locality  місто Харків
          region    Харківська область
          country   ua
        TEXT

      assert_equal 0, code
      assert_equal "#{expected}\n", output
      assert_empty error

      code, output, error = run_cli(["requests", "get", "9", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert_equal "ua", parsed["country"].as_s

      code, output, error = run_cli(["requests", "get", "9", "--format=markdown"], api_env(server))
      lines = output.lines
      headings = lines[0].split('|').map(&.strip).reject(&.empty?)
      cells = lines[2].split('|').map(&.strip).reject(&.empty?)
      country_index = headings.index("country")

      assert_equal 0, code
      assert_empty error
      assert country_index
      assert_equal "ua", cells[country_index.not_nil!]
    end
  end

  def test_get_in_text_orders_description_and_availability_after_product
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 10, "type": "print", "state": "confirmed", "priority": "high", "product": {"name_uk": "Tourniquet"}, "quantity": "10", "minimal_fulfillment_quantity": "10", "description_uk": "Опис", "description_en": "Description", "always_available": false, "deadline_date": "2026-12-25T22:00:00Z", "created_at": "2026-12-20T09:38:00Z"}))

      code, output, error = run_cli(["requests", "get", "10"], api_env(server))

      keys = output.lines
        .reject(&.starts_with?("  "))
        .reject(&.empty?)
        .map(&.split(/\s+/, 2).first)
      product_index = keys.index("product")

      assert_equal 0, code
      assert_empty error
      assert product_index
      assert_equal ["id", "type", "state", "priority"], keys[0...product_index.not_nil!]
      assert_equal ["description_uk", "description_en", "always_available", "quantity", "minimal_fulfillment_quantity", "deadline_date", "created_at"], keys[(product_index.not_nil! + 1)..]
      assert_includes output, "product\n  name  Tourniquet\n"
      assert_includes output, "Опис"
      assert_includes output, "Description"
      always_line = output.lines.find(&.starts_with?("always_available"))
      assert always_line
      assert always_line.not_nil!.ends_with?("false")

      code, output, error = run_cli(["requests", "get", "10", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert_equal ["id", "type", "state", "priority", "product", "quantity", "minimal_fulfillment_quantity", "description_uk", "description_en", "always_available", "deadline_date", "created_at"], parsed.as_h.keys
      assert_equal "Tourniquet", parsed["product"].as_s
      assert_equal "Опис", parsed["description_uk"].as_s
      assert_equal "false", parsed["always_available"].as_s

      code, output, error = run_cli(["requests", "get", "10", "--format=markdown"], api_env(server))
      lines = output.lines
      headings = lines[0].split('|').map(&.strip).reject(&.empty?)
      cells = lines[2].split('|').map(&.strip).reject(&.empty?)

      assert_equal 0, code
      assert_empty error
      assert_equal ["id", "type", "state", "priority", "product", "quantity", "minimal_fulfillment_quantity", "description_uk", "description_en", "always_available", "deadline_date", "created_at"], headings
      assert_equal "Tourniquet", cells[headings.index("product").not_nil!]
      assert_equal "Опис", cells[headings.index("description_uk").not_nil!]
      assert_equal "false", cells[headings.index("always_available").not_nil!]
    end
  end

  def test_get_in_text_maps_filament_type_ids_to_names
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 11, "type": "print", "state": "confirmed", "quantity": "1", "product": {"name_uk": "Tourniquet"}, "print_details": {"filament_type_ids": [2, 3], "colors": ["any", "dark"]}, "created_at": "2026-11-30T10:00:00Z"}))
      server.request_records << JSON.parse(%({"id": 12, "type": "print", "state": "confirmed", "quantity": "1", "product": {"name_uk": "Tourniquet"}, "print_details": {"filament_type_ids": [2, 3, 99]}, "created_at": "2026-11-30T10:00:00Z"}))

      code, output, error = run_cli(["requests", "get", "11"], api_env(server))
      filament_line = output.lines.find(&.starts_with?("  filament_type_ids"))

      assert_equal 0, code
      assert_empty error
      assert filament_line
      assert_includes filament_line.not_nil!, "ABS, PETG"
      refute_includes output, "2, 3"
      assert_includes output, "any, dark"

      code, output, error = run_cli(["requests", "get", "12"], api_env(server))
      fallback_line = output.lines.find(&.starts_with?("  filament_type_ids"))

      assert_equal 0, code
      assert_empty error
      assert fallback_line
      assert_includes fallback_line.not_nil!, "ABS, PETG, 99"

      code, output, error = run_cli(["requests", "get", "11", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert_equal %({"filament_type_ids":[2,3],"colors":["any","dark"]}), parsed["print_details"].as_s

      code, output, error = run_cli(["requests", "get", "11", "--format=markdown"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, %({"filament_type_ids":[2,3],"colors":["any","dark"]})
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
      assert_equal "Patch", parsed["product"].as_s
    end
  end

  def test_get_in_json_keeps_print_specs_as_strings
    with_server do |server|
      code, output, error = run_cli(
        ["requests", "get", "1", "--format=json"],
        api_env(server),
      )
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert_equal ["Tourniquet x 4", "Patch x 6"], parsed["print_specs"].as_a.map(&.as_s)
      assert_equal "1", parsed["id"].as_s
      assert_equal "print", parsed["type"].as_s
      assert_equal "confirmed", parsed["state"].as_s
      assert_equal "10", parsed["quantity"].as_s
      assert_equal "Tourniquet", parsed["product"].as_s
    end
  end

  def test_get_in_markdown_joins_print_specs_in_its_column
    with_server do |server|
      code, output, error = run_cli(
        ["requests", "get", "1", "--format=markdown"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_includes output, "print_specs"
      assert_includes output, "| Tourniquet x 4, Patch x 6 |"
    end
  end

  def test_get_omits_print_specs_when_the_request_has_none
    with_server do |server|
      code, output, error = run_cli(["requests", "get", "2"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "reserved"
      assert_includes output, "Patch"
      refute_includes output, "print_specs"
    end
  end

  def test_get_handles_an_empty_print_specs_list
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 3, "type": "print", "state": "confirmed", "quantity": 1, "product_print_specs": [], "created_at": "2026-11-30T12:00:00Z"}))

      code, output, error = run_cli(["requests", "get", "3"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "confirmed"
      refute_includes output, "print_specs"
      refute_includes output, "{"

      code, output, error = run_cli(["requests", "get", "3", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      refute parsed.as_h.has_key?("print_specs")
      assert_equal "confirmed", parsed["state"].as_s

      code, output, error = run_cli(["requests", "get", "3", "--format=markdown"], api_env(server))

      assert_equal 0, code
      assert_empty error
      refute_includes output, "print_specs"
      assert_includes output, "confirmed"
    end
  end

  def test_get_omits_null_and_non_array_print_specs
    ["null", %("nope"), "{}"].each_with_index do |value, index|
      with_server do |server|
        id = 4 + index
        server.request_records << JSON.parse(%({"id": #{id}, "type": "print", "state": "confirmed", "quantity": 1, "product_print_specs": #{value}, "created_at": "2026-11-30T12:00:00Z"}))

        code, output, error = run_cli(["requests", "get", "#{id}"], api_env(server))

        assert_equal 0, code
        assert_empty error
        assert_includes output, "confirmed"
        refute_includes output, "print_specs"

        code, output, error = run_cli(["requests", "get", "#{id}", "--format=json"], api_env(server))
        parsed = JSON.parse(output)

        assert_equal 0, code
        assert_empty error
        refute parsed.as_h.has_key?("print_specs")
        assert_equal "print", parsed["type"].as_s

        code, output, error = run_cli(["requests", "get", "#{id}", "--format=markdown"], api_env(server))

        assert_equal 0, code
        assert_empty error
        refute_includes output, "print_specs"
        assert_includes output, "confirmed"
      end
    end
  end

  def test_get_handles_malformed_print_specs_entries
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 3, "type": "print", "state": "confirmed", "quantity": 1, "product_print_specs": ["not-a-spec", {"id": 103, "quantity": 2}, {"id": 104, "name_uk": {"x": 1}, "quantity": 4}, {"id": 105, "name": "", "name_uk": "Gauze", "quantity": 2}, {"quantity": 9}], "created_at": "2026-11-30T12:00:00Z"}))

      code, output, error = run_cli(["requests", "get", "3"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "confirmed"
      assert_includes output, <<-TEXT
        print_specs
          - name: 103
            quantity: 2
            print_details:
          - name: 104
            quantity: 4
            print_details:
          - name: Gauze
            quantity: 2
            print_details:
        TEXT
      refute_includes output, "{"
      refute_includes output, "["
      refute_includes output, "9"

      code, output, error = run_cli(["requests", "get", "3", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert_equal ["103 x 2", "104 x 4", "Gauze x 2"], parsed["print_specs"].as_a.map(&.as_s)

      code, output, error = run_cli(["requests", "get", "3", "--format=markdown"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "| 103 x 2, 104 x 4, Gauze x 2 |"
      refute_includes output, "{"
      refute_includes output, "["
      refute_includes output, "9"
    end
  end

  def test_get_keeps_print_specs_with_missing_quantity
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 13, "type": "print", "state": "confirmed", "quantity": 1, "product": {"name_uk": "Tourniquet"}, "product_print_specs": [{"id": 201, "name": "Spec A", "name_uk": "Spec A", "name_en": "Spec A", "quantity": null}, {"id": 202, "name_uk": "Spec B"}], "created_at": "2026-11-30T12:00:00Z"}))

      code, output, error = run_cli(["requests", "get", "13"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, <<-TEXT
        print_specs
          - name: Spec A
            quantity:
            print_details:
          - name: Spec B
            quantity:
            print_details:
        TEXT
    end
  end

  def test_get_falls_back_to_print_specs_endpoint_when_missing
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 14, "type": "PrintRequest", "state": "confirmed", "quantity": 15000, "product": {"name": "Проект 1", "name_uk": "Проект 1", "name_en": "Project 1"}, "created_at": "2026-12-20T09:38:00Z"}))
      server.request_print_spec_records["14"] = [
        JSON.parse(%({"name": "Проект 1", "name_uk": "Проект 1", "name_en": "", "quantity": 1})),
        JSON.parse(%({"name": "Корпус", "name_uk": "Корпус", "name_en": "", "quantity": 1})),
      ]

      code, output, error = run_cli(["requests", "get", "14"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, <<-TEXT
        print_specs
          - name: Проект 1
            quantity: 1
            print_details:
          - name: Корпус
            quantity: 1
            print_details:
        TEXT

      code, output, error = run_cli(["requests", "get", "14", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert_equal ["Проект 1 x 1", "Корпус x 1"], parsed["print_specs"].as_a.map(&.as_s)
      assert server.calls.any? { |call| call.path == "/api/requests/14/print_specs" }
    end
  end

  def test_get_in_text_renders_print_spec_details
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 16, "type": "PrintRequest", "state": "confirmed", "quantity": 5, "product": {"name": "Tourniquet", "name_uk": "Tourniquet"}, "created_at": "2026-12-20T11:00:00Z"}))
      server.request_print_spec_records["16"] = [
        JSON.parse(%({"name": "Detailed Spec", "name_uk": "Detailed Spec", "name_en": "", "quantity": 2, "print_weight": 12.5, "supports": false, "color": "any", "filament_type_ids": [2, 3], "nozzle_diameters": ["0.4", "0.6"], "layer_height": "0.2", "infill": "20%", "bottom_layers": "3", "top_layers": "4", "wall_lines_count": "2", "model_height": 50, "model_length": 100, "model_width": 60, "print_time": 120, "resolution": 200, "optimized": true, "post_processing_enabled": true, "post_processing_uk": "Фарбування", "post_processing_en": "Painting", "product_infill_type_id": 7, "supports_weight": 3.5})),
      ]

      code, output, error = run_cli(["requests", "get", "16"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, <<-TEXT
        print_specs
          - name: Detailed Spec
            quantity: 2
            print_details:
              print_weight: 12.5
              supports: false
              color: any
              filament_type_ids: ABS, PETG
              nozzle_diameters: 0.4, 0.6
              layer_height: 0.2
              infill: 20%
              bottom_layers: 3
              top_layers: 4
              wall_lines_count: 2
              model_height: 50
              model_length: 100
              model_width: 60
              print_time: 120
              resolution: 200
              optimized: true
              post_processing_enabled: true
              post_processing_uk: Фарбування
              post_processing_en: Painting
              product_infill_type_id: 7
              supports_weight: 3.5
        TEXT

      code, output, error = run_cli(["requests", "get", "16", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert_equal ["Detailed Spec x 2"], parsed["print_specs"].as_a.map(&.as_s)
    end
  end

  def test_get_in_text_sanitizes_post_processing_html
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 17, "type": "PrintRequest", "state": "confirmed", "quantity": 1, "product": {"name": "Tourniquet", "name_uk": "Tourniquet"}, "created_at": "2026-12-20T12:00:00Z"}))
      server.request_print_spec_records["17"] = [
        JSON.parse(%({"name": "Post Spec", "name_uk": "Post Spec", "name_en": "", "quantity": 1, "post_processing_uk": "<p>видалити&nbsp;підтримки&nbsp;</p>", "post_processing_en": "<p>Remove&nbsp;support</p>"})),
      ]

      code, output, error = run_cli(["requests", "get", "17"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "      post_processing_uk: видалити підтримки\n"
      assert_includes output, "      post_processing_en: Remove support\n"
      refute_includes output, "<p>"
      refute_includes output, "</p>"
      refute_includes output, "&nbsp;"

      code, output, error = run_cli(["requests", "get", "17", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert_equal ["Post Spec x 1"], parsed["print_specs"].as_a.map(&.as_s)

      code, output, error = run_cli(["requests", "get", "17", "--format=markdown"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "Post Spec x 1"
    end
  end

  def test_get_in_text_orders_location_then_print_details_then_print_specs
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 15, "type": "PrintRequest", "state": "confirmed", "quantity": 1, "product": {"name": "Tourniquet", "name_uk": "Tourniquet"}, "location": {"locality": "місто Київ", "region": "Київська область"}, "print_details": {"supports": false}, "product_print_specs": [{"name": "Spec A", "quantity": 2}], "created_at": "2026-12-20T10:00:00Z"}))

      code, output, error = run_cli(["requests", "get", "15"], api_env(server))
      location_index = output.index("\nlocation\n")
      details_index = output.index("\nprint_details\n")
      specs_index = output.index("\nprint_specs\n")

      assert_equal 0, code
      assert_empty error
      assert location_index
      assert details_index
      assert specs_index
      assert location_index.not_nil! < details_index.not_nil!
      assert details_index.not_nil! < specs_index.not_nil!
      assert_includes output, "  - name: Spec A\n    quantity: 2\n    print_details:"
    end
  end

  def test_get_omits_highlighted_field
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 3, "type": "print", "state": "confirmed", "quantity": 1, "product": {"name": "Tourniquet", "name_uk": "Джгут"}, "highlighted": "normal", "created_at": "2026-11-30T12:00:00Z"}))

      code, output, error = run_cli(["requests", "get", "3"], api_env(server))

      assert_equal 0, code
      assert_empty error
      refute_includes output, "highlighted"

      code, output, error = run_cli(["requests", "get", "3", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      refute parsed.as_h.has_key?("highlighted")

      code, output, error = run_cli(["requests", "get", "3", "--format=markdown"], api_env(server))

      assert_equal 0, code
      assert_empty error
      refute_includes output, "highlighted"
    end
  end

  def test_get_omits_color_field
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 8, "type": "print", "state": "confirmed", "quantity": 2, "product": {"name_uk": "Tourniquet"}, "color": "dark", "created_at": "2026-11-30T12:00:00Z"}))

      code, output, error = run_cli(["requests", "get", "8"], api_env(server))

      assert_equal 0, code
      assert_empty error
      refute_includes output, "color"
      refute_includes output, "dark"
      assert_includes output, "Tourniquet"

      code, output, error = run_cli(["requests", "get", "8", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      refute parsed.as_h.has_key?("color")
      refute_includes output, "color"
      refute_includes output, "dark"
      assert_equal "Tourniquet", parsed["product"].as_s

      code, output, error = run_cli(["requests", "get", "8", "--format=markdown"], api_env(server))

      assert_equal 0, code
      assert_empty error
      refute_includes output, "color"
      refute_includes output, "dark"
      assert_includes output, "Tourniquet"
    end
  end

  def test_get_renders_product_name_field
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 4, "type": "print", "state": "confirmed", "quantity": 1, "product": {"name": "Chosen", "name_uk": "Обране", "name_en": "Chosen"}, "created_at": "2026-11-30T12:00:00Z"}))

      code, output, error = run_cli(["requests", "get", "4"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "Обране"
      refute_includes output, "Chosen"

      code, output, error = run_cli(["requests", "get", "4", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert_equal "Обране", parsed["product"].as_s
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

  def test_get_refuses_an_id_that_is_not_a_positive_number_before_the_api_call
    ["0", "-1", "abc", "1.5"].each do |id|
      with_server do |server|
        code, output, error = run_cli(["requests", "get", "--", id], api_env(server))

        assert_equal 2, code
        assert_empty output
        assert_equal "drarctl: requests get id needs a positive number\n", error
        assert_empty server.calls
      end
    end
  end

  def test_get_accepts_an_id_larger_than_int32
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 2147483648, "type": "print", "state": "confirmed", "quantity": 1, "product": {"name_uk": "Tourniquet"}, "created_at": "2026-11-30T10:00:00Z"}))

      code, output, error = run_cli(["requests", "get", "2147483648"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "/api/requests/2147483648", server.calls.last.path
      assert_includes output, "2147483648"
      assert_includes output, "Tourniquet"
    end
  end

  def test_fulfillment_requests_list_falls_back_to_the_plain_product_name
    with_server do |server|
      server.fulfillment_request_records.clear
      server.fulfillment_request_records << JSON.parse(%({"id": 10, "state": "approved", "request": {"id": 1, "product": {"name": "Patch"}}, "reserved": 1, "printed": 0, "shipped": 0, "created_at": "2026-11-30T10:00:00Z", "updated_at": "2026-11-30T10:00:00Z"}))

      code, output, error = run_cli(["fulfillment-requests", "list"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "Patch"
    end
  end

  def test_fulfillment_requests_list_forwards_a_request_id_larger_than_int32
    with_server do |server|
      code, _output, error = run_cli(["fulfillment-requests", "list", "--request-id=2147483648"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "2147483648", query(server)["request_id"]?
    end
  end

  def test_get_sends_an_accepted_id_as_a_canonical_decimal
    {" 1" => "1", "1 " => "1", "+1" => "1", "001" => "1"}.each do |given, canonical|
      with_server do |server|
        code, output, error = run_cli(["requests", "get", given], api_env(server))

        assert_equal 0, code
        assert_empty error
        assert_includes output, "Tourniquet"
        assert_equal "#{Drar::Client::REQUESTS_PATH}/#{canonical}", server.calls.last.path
        server.calls.each do |call|
          assert_equal canonical, call.path.split('/')[3], "expected #{given.inspect} to reach the API as #{canonical.inspect}, got #{call.path.inspect}"
        end
      end
    end
  end

  def test_get_of_an_unknown_request_is_a_failure
    with_server do |server|
      code, output, error = run_cli(["requests", "get", "999"], api_env(server))

      assert_equal 1, code
      assert_empty output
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
