require "json"
require "minitest/autorun"
require "uri"

require "../../cli"
require "../test_helper"

# :nodoc:
class CLICommandsRequestsTest < Minitest::Test
  include Drar::CLI::TestHelper

  RESET  = "\e[0m"
  ACCENT = "\e[1;36m"

  def no_env : Hash(String, String)
    Hash(String, String).new
  end

  # The parameters of the last API call, decoded.
  private def query(server : Drar::Fake::Server) : URI::Params
    URI::Params.parse(server.calls.last.query || "")
  end

  # The lines under the *title* section heading, up to the next line that is
  # not indented, or nil when the heading is not printed.
  private def section(output : String, title : String) : Array(String)?
    lines = output.lines
    start = lines.index { |line| line == title }
    return unless start

    body = lines[(start + 1)..]
    stop = body.index { |line| !line.empty? && !line.starts_with?("  ") }
    stop ? body[0, stop] : body
  end

  # The two curator contacts from the production request payload sample.
  private def curators_contact_info_json : String
    %q([{"nickname":"Вольнов","telegram":"volnov","whatsapp_pressmen":"+380 93 933 5924","signal_pressman":"drukarmy.01","avatar_url":"https://www.gravatar.com/avatar/e3eae15a6e566fcf1f954da9eaa2acf40f0efa69a18ef497dce69b3fcefec90f?d=mp&r=g&s=50"},{"nickname":"Axon","telegram":"hmbvb","whatsapp_pressmen":"+38 093 494 43 62","signal_pressman":"","avatar_url":"https://www.gravatar.com/avatar/cdca9c28c426877a4c0d158f011996528949c385e9c7a620faaee2722d4802d4?d=mp&r=g&s=50"}])
  end

  # The product contact fallbacks from the production request payload sample.
  private def pressman_product_json : String
    %q({"name_uk":"Patch","contacts_for_pressman":"<div class=\"trix-content\">\n  <div>Telegram: @megazvezd</div>\n</div>\n","curator_contacts":["0979049727"]})
  end

  # Print specs carrying STL files, and a plain spec without STL data.
  private def stl_print_specs_json : String
    %q([{"id": 201, "name": "Spec A", "quantity": 2, "stl_filename": "model-a.stl", "stl_file_url": "https://example.org/model-a.stl"}, {"id": 202, "name": "Spec B", "quantity": 3, "stl_filename": "model-b.stl", "stl_file_url": "https://example.org/model-b.stl"}])
  end

  private def plain_print_specs_json : String
    %q([{"id": 203, "name": "Plain Spec", "quantity": 1}])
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
      description_index = keys.index("description")
      assert description_index
      assert_equal ["always_available", "quantity", "minimal_fulfillment_quantity", "deadline_date", "created_at"], keys[(product_index.not_nil! + 1)...description_index.not_nil!]
      assert_equal ["description"], keys[description_index.not_nil!..]
      assert_includes output, "product\n  name  Tourniquet\n"
      assert_equal ["  Опис"], section(output, "description")
      refute_includes output, "Description"
      refute_includes output, "description_uk"
      refute_includes output, "description_en"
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

  def test_get_in_text_puts_the_curator_section_after_product_and_before_the_other_sections
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 901, "type": "print", "state": "confirmed", "quantity": 1, "product": {"name_uk": "Tourniquet"}, "curator": {"name": "Olena", "telegram": "@olena"}, "location": {"region": "Київська область"}, "print_details": {"supports": false}, "product_print_specs": [{"name": "Spec A", "quantity": 2}], "printed": 1, "created_at": "2026-12-20T10:00:00Z"}))

      code, output, error = run_cli(["requests", "get", "901"], api_env(server))

      assert_equal 0, code
      assert_empty error
      indexes = ["product", "curator", "location", "print_details", "print_specs", "progress"].map do |title|
        index = output.index("\n#{title}\n")
        assert index, "missing #{title} section in:\n#{output}"
        index.not_nil!
      end
      assert_equal indexes.sort, indexes
    end
  end

  def test_get_in_color_accents_the_curator_id_and_leaves_the_name_plain
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 50, "state": "confirmed", "curator": {"id": 42, "name": "Olena"}}))

      code, output, error = run_cli(["requests", "get", "50", "--color"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "#{ACCENT}42#{RESET}"
      assert_includes output, "  Olena"
      refute_includes output, "#{ACCENT}Olena#{RESET}"
    end
  end

  def test_get_in_text_aligns_the_curator_keys_to_the_widest_key
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 902, "state": "confirmed", "curator": {"phone": "+380", "name": "Olena", "telegram": "@olena"}}))

      code, output, error = run_cli(["requests", "get", "902"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal [
        "  name      Olena",
        "  telegram  @olena",
        "  phone     +380",
      ], section(output, "curator")
    end
  end

  def test_get_in_text_orders_known_curator_keys_before_unknown_ones_in_payload_order
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 903, "state": "confirmed", "curator": {"alpha_extra": "a", "avatar": "av", "name": "n", "signal_pressman": "sp", "email": "e", "id": 7, "region": "r", "telegram": "t", "avatar_url": "au", "country": "c", "phone": "p", "whatsapp_pressmen": "wp", "nickname": "ni", "code": "co", "signal": "s", "whatsapp": "w", "zeta_extra": "z"}}))

      code, output, error = run_cli(["requests", "get", "903"], api_env(server))

      assert_equal 0, code
      assert_empty error
      body = section(output, "curator")
      refute_nil body
      keys = body.not_nil!.map(&.strip.split(/\s+/, 2).first)
      assert_equal %w[
        name nickname code id telegram email phone whatsapp whatsapp_pressmen
        signal signal_pressman region country avatar_url avatar
        alpha_extra zeta_extra
      ], keys
    end
  end

  def test_get_in_text_flattens_nested_curator_objects_and_joins_scalar_arrays
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 904, "state": "confirmed", "curator": {"name": "Olena", "curator_contact_info": {"whatsapp_customers": "@wa", "phone": ""}, "roles": ["curator", "pressman"], "languages": ["uk", "en"]}}))

      code, output, error = run_cli(["requests", "get", "904"], api_env(server))

      assert_equal 0, code
      assert_empty error
      body = section(output, "curator")
      refute_nil body
      lines = body.not_nil!
      assert_includes lines, "  curator_contact_info.whatsapp_customers  @wa"
      assert lines.any? { |line| line.starts_with?("  roles") && line.ends_with?("curator, pressman") }
      assert lines.any? { |line| line.starts_with?("  languages") && line.ends_with?("uk, en") }
      refute lines.any?(&.includes?("phone"))
      refute lines.any?(&.includes?("{"))
      refute lines.any?(&.includes?("["))
    end
  end

  def test_get_in_text_prints_each_curator_array_entry_as_a_block
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 905, "state": "confirmed", "curator": [{"name": "Olena", "telegram": "@o"}, {"name": "Ivan", "phone": "123"}]}))

      code, output, error = run_cli(["requests", "get", "905"], api_env(server))

      assert_equal 0, code
      assert_empty error
      body = section(output, "curator")
      refute_nil body
      lines = body.not_nil!
      assert_equal 2, lines.count(&.lstrip.starts_with?("- "))
      assert lines.any?(&.includes?("Olena"))
      assert lines.any?(&.includes?("@o"))
      assert lines.any?(&.includes?("Ivan"))
      assert lines.any?(&.includes?("123"))
      refute lines.any?(&.includes?("{"))
      refute lines.any?(&.includes?("["))
    end
  end

  def test_get_in_text_omits_the_curator_section_for_unusable_values
    cases = [
      %("curator": null),
      %("curator": {}),
      %("curator": "nope"),
      %("curator": []),
      %("curator": 42),
      %("curator": null, "user": null),
    ]

    cases.each_with_index do |fields, index|
      with_server do |server|
        id = 910 + index
        server.request_records << JSON.parse(%({"id": #{id}, "state": "confirmed", #{fields}}))

        code, output, error = run_cli(["requests", "get", "#{id}"], api_env(server))

        assert_equal 0, code, fields
        assert_empty error, fields
        assert_nil section(output, "curator"), "unexpected curator section for #{fields}:\n#{output}"
        refute output.lines.any? { |line| line.rstrip == "curator" }, fields
        refute_includes output, "null", fields
      end
    end
  end

  def test_get_in_text_prints_only_present_non_blank_curator_fields
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 920, "state": "confirmed", "curator": {"name": null, "telegram": "@x", "phone": ""}}))

      code, output, error = run_cli(["requests", "get", "920"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal ["  telegram  @x"], section(output, "curator")
    end
  end

  def test_get_in_text_prints_a_curator_id_as_the_id_field
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 921, "state": "confirmed", "curator_id": 77}))

      code, output, error = run_cli(["requests", "get", "921"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal ["  id  77"], section(output, "curator")
    end
  end

  def test_get_in_text_falls_back_to_the_user_for_the_curator_section
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 922, "state": "confirmed", "user": {"telegram": "@olena", "nickname": "olena"}}))

      code, output, error = run_cli(["requests", "get", "922"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal ["  nickname  olena", "  telegram  @olena"], section(output, "curator")
    end
  end

  def test_get_in_text_falls_back_to_the_real_admin_user_shape_for_the_curator_section
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 960, "state": "confirmed", "user": {"id": 77, "code": "CUR77", "name": "Olena Kovalenko", "nickname": "olena", "telegram": "@olena"}}))

      code, output, error = run_cli(["requests", "get", "960"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal [
        "  name      Olena Kovalenko",
        "  nickname  olena",
        "  code      CUR77",
        "  id        77",
        "  telegram  @olena",
      ], section(output, "curator")
    end
  end

  def test_get_in_text_prefers_the_curator_object_over_curator_id_and_user
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 923, "state": "confirmed", "curator": {"name": "Olena"}, "curator_id": 77, "user": {"nickname": "fallback"}}))

      code, output, error = run_cli(["requests", "get", "923"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal ["  name  Olena"], section(output, "curator")
    end
  end

  def test_get_in_text_prefers_curator_id_over_the_user
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 924, "state": "confirmed", "curator_id": 77, "user": {"nickname": "fallback"}}))

      code, output, error = run_cli(["requests", "get", "924"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal ["  id  77"], section(output, "curator")
    end
  end

  def test_get_in_json_keeps_curator_user_and_curator_id_in_the_record
    with_server do |server|
      code, output, error = run_cli(["requests", "get", "2", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert parsed.as_h.has_key?("curators_contact_info")
      assert_equal "tg:@volnov", parsed["contact"].as_s
      assert_includes output, "Вольнов"
      assert_includes output, "volnov"
      assert_includes output, "hmbvb"

      server.request_records << JSON.parse(%({"id": 930, "state": "confirmed", "curator_id": 77, "user": {"nickname": "olena", "telegram": "@olena"}}))
      code, output, error = run_cli(["requests", "get", "930", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert parsed.as_h.has_key?("curator_id")
      assert_equal "77", parsed["curator_id"].as_s
      user = parsed["user"]?
      refute_nil user
      user_text = user.not_nil!.as_s?
      refute_nil user_text, "expected the user as a compact JSON string, got #{user}"
      assert_equal "olena", JSON.parse(user_text.not_nil!)["nickname"].as_s
    end
  end

  def test_get_in_markdown_keeps_the_curator_cell_and_prints_no_empty_heading
    with_server do |server|
      code, output, error = run_cli(["requests", "get", "2", "--format=markdown"], api_env(server))
      lines = output.lines
      headings = lines[0].split('|')[1...-1].map(&.strip)
      cells = lines[2].split('|')[1...-1].map(&.strip)
      index = headings.index("curator") || headings.index("curators_contact_info")

      assert_equal 0, code
      assert_empty error
      refute_nil index
      assert headings.any?(&.includes?("curator"))
      assert_includes cells[index.not_nil!], "Вольнов"
      assert_includes cells[index.not_nil!], "volnov"

      server.request_records.clear
      server.request_records << JSON.parse(%({"id": 931, "state": "confirmed"}))
      code, output, error = run_cli(["requests", "get", "931", "--format=markdown"], api_env(server))

      assert_equal 0, code
      assert_empty error
      refute_includes output, "curator"
    end
  end

  def test_get_in_json_keeps_a_partial_curator_as_a_compact_json_string
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 950, "state": "confirmed", "curator": {"name": "Olena", "telegram": "@olena"}}))

      code, output, error = run_cli(["requests", "get", "950", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      curator_text = parsed["curator"].as_s?
      refute_nil curator_text
      assert_equal JSON.parse(%({"name":"Olena","telegram":"@olena"})), JSON.parse(curator_text.not_nil!)
    end
  end

  def test_get_in_json_keeps_a_null_curator_key
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 951, "state": "confirmed", "curator": null}))

      code, output, error = run_cli(["requests", "get", "951", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert parsed.as_h.has_key?("curator")
      assert_nil parsed["curator"]?.try(&.raw)
    end
  end

  def test_get_in_json_omits_a_missing_curator_key
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 952, "state": "confirmed"}))

      code, output, error = run_cli(["requests", "get", "952", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      refute parsed.as_h.has_key?("curator")
    end
  end

  def test_get_in_markdown_keeps_a_partial_curator_cell
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 953, "state": "confirmed", "curator": {"name": "Olena", "telegram": "@olena"}}))

      code, output, error = run_cli(["requests", "get", "953", "--format=markdown"], api_env(server))
      lines = output.lines
      headings = lines[0].split('|')[1...-1].map(&.strip)
      cells = lines[2].split('|')[1...-1].map(&.strip)

      assert_equal 0, code
      assert_empty error
      assert_includes headings, "curator"
      index = headings.index("curator").not_nil!
      assert_equal JSON.parse(%({"name":"Olena","telegram":"@olena"})), JSON.parse(cells[index])
    end
  end

  def test_get_in_markdown_keeps_a_null_curator_cell_blank
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 954, "state": "confirmed", "curator": null}))

      code, output, error = run_cli(["requests", "get", "954", "--format=markdown"], api_env(server))
      lines = output.lines
      headings = lines[0].split('|')[1...-1].map(&.strip)
      cells = lines[2].split('|')[1...-1].map(&.strip)

      assert_equal 0, code
      assert_empty error
      refute_includes output, "null"
      assert_includes headings, "curator"
      assert_equal "", cells[headings.index("curator").not_nil!]
    end
  end

  def test_get_in_markdown_omits_a_missing_curator_column
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 955, "state": "confirmed"}))

      code, output, error = run_cli(["requests", "get", "955", "--format=markdown"], api_env(server))
      headings = output.lines[0].split('|')[1...-1].map(&.strip)

      assert_equal 0, code
      assert_empty error
      refute_includes headings, "curator"
      refute_includes output, "curator"
    end
  end

  def test_get_in_text_falls_back_to_curator_id_when_the_curator_object_is_empty
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 956, "state": "confirmed", "curator": {}, "curator_id": 77}))

      code, output, error = run_cli(["requests", "get", "956"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal ["  id  77"], section(output, "curator")
    end
  end

  def test_get_in_text_renders_curators_contact_info_as_blocks_after_product_before_other_sections
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 970, "type": "print", "state": "confirmed", "quantity": 1, "product": #{pressman_product_json}, "contact": "tg:@volnov", "curators_contact_info": #{curators_contact_info_json}, "location": {"region": "Київська область"}, "print_details": {"supports": false}, "product_print_specs": [{"name": "Spec A", "quantity": 2}], "printed": 1, "created_at": "2026-12-20T10:00:00Z"}))

      code, output, error = run_cli(["requests", "get", "970"], api_env(server))

      assert_equal 0, code
      assert_empty error
      indexes = ["product", "curator", "location", "print_details", "print_specs", "progress"].map do |title|
        index = output.index("\n#{title}\n")
        assert index, "missing #{title} section in:\n#{output}"
        index.not_nil!
      end
      assert_equal indexes.sort, indexes

      body = section(output, "curator")
      refute_nil body
      lines = body.not_nil!
      assert_equal 2, lines.count(&.strip.starts_with?("- nickname"))
      assert_equal %w[
        nickname telegram whatsapp_pressmen signal_pressman avatar_url
        nickname telegram whatsapp_pressmen avatar_url
      ], lines.map(&.strip.lchop("- ").split(/\s+/, 2).first)
      assert lines.any? { |line| line.includes?("nickname") && line.includes?("Вольнов") }
      assert lines.any? { |line| line.includes?("telegram") && line.includes?("volnov") }
      assert lines.any? { |line| line.includes?("whatsapp_pressmen") && line.includes?("+380 93 933 5924") }
      assert lines.any? { |line| line.includes?("signal_pressman") && line.includes?("drukarmy.01") }
      assert lines.any? { |line| line.includes?("avatar_url") && line.includes?("https://www.gravatar.com/avatar/e3eae15a6e566fcf1f954da9eaa2acf40f0efa69a18ef497dce69b3fcefec90f?d=mp&r=g&s=50") }
      assert lines.any? { |line| line.includes?("nickname") && line.includes?("Axon") }
      assert lines.any? { |line| line.includes?("telegram") && line.includes?("hmbvb") }
      assert lines.any? { |line| line.includes?("whatsapp_pressmen") && line.includes?("+38 093 494 43 62") }
      assert lines.any? { |line| line.includes?("avatar_url") && line.includes?("https://www.gravatar.com/avatar/cdca9c28c426877a4c0d158f011996528949c385e9c7a620faaee2722d4802d4?d=mp&r=g&s=50") }
      assert_equal 1, lines.count(&.includes?("signal_pressman"))
      refute lines.any?(&.includes?("{"))
      refute lines.any?(&.includes?("["))
      refute_includes output, "curators_contact_info"
      refute_includes output, "contacts_for_pressman"
      refute_includes output, "curator_contacts"
      refute_includes output, "@megazvezd"
      refute_includes output, "0979049727"
    end
  end

  def test_get_in_text_prefers_curators_contact_info_over_a_curator_object
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 971, "state": "confirmed", "curators_contact_info": [{"nickname": "Вольнов", "telegram": "volnov"}], "curator": {"name": "Synthetic Curator", "nickname": "synthetic", "telegram": "@synthetic"}}))

      code, output, error = run_cli(["requests", "get", "971"], api_env(server))

      assert_equal 0, code
      assert_empty error
      body = section(output, "curator")
      refute_nil body
      lines = body.not_nil!
      assert_equal 1, lines.count(&.strip.starts_with?("- nickname"))
      assert lines.any? { |line| line.includes?("nickname") && line.includes?("Вольнов") }
      assert lines.any? { |line| line.includes?("telegram") && line.includes?("volnov") }
      refute_includes output, "Synthetic Curator"
      refute_includes output, "synthetic"
      refute_includes output, "@synthetic"
      refute_includes output, "curators_contact_info"
    end
  end

  def test_get_in_text_falls_back_to_contact_when_curators_contact_info_is_absent_empty_or_null
    [
      %("contact": "tg:@volnov"),
      %("curators_contact_info": [], "contact": "tg:@volnov"),
      %("curators_contact_info": null, "contact": "tg:@volnov"),
    ].each_with_index do |fields, index|
      with_server do |server|
        id = 972 + index
        server.request_records << JSON.parse(%({"id": #{id}, "state": "confirmed", #{fields}}))

        code, output, error = run_cli(["requests", "get", "#{id}"], api_env(server))

        assert_equal 0, code, fields
        assert_empty error, fields
        body = section(output, "curator")
        refute_nil body, "missing curator section for #{fields}:\n#{output}"
        lines = body.not_nil!
        assert lines.any? { |line| line.strip.starts_with?("contact") && line.ends_with?("tg:@volnov") }, "missing contact line for #{fields}:\n#{output}"
        refute lines.any?(&.includes?("{"))
        refute lines.any?(&.includes?("["))
        refute_includes output, "curators_contact_info", fields
      end
    end
  end

  def test_get_in_text_falls_back_to_product_contacts_for_pressman_with_sanitized_html
    with_server do |server|
      server.request_records << JSON.parse(%q({"id": 975, "state": "confirmed", "product": {"name_uk": "Patch", "contacts_for_pressman": "<div class=\"trix-content\">\n  <div>Telegram: @megazvezd</div>\n</div>\n"}}))

      code, output, error = run_cli(["requests", "get", "975"], api_env(server))

      assert_equal 0, code
      assert_empty error
      body = section(output, "curator")
      refute_nil body
      lines = body.not_nil!
      assert lines.any? { |line| line.strip.starts_with?("contacts_for_pressman") && line.ends_with?("Telegram: @megazvezd") }, "missing sanitized pressman contacts:\n#{output}"
      refute_includes output, "<div"
      refute_includes output, "trix-content"
      refute lines.any?(&.includes?("{"))
      refute lines.any?(&.includes?("["))
      refute_includes output, "curators_contact_info"
    end
  end

  def test_get_in_text_falls_back_to_product_curator_contacts
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 976, "state": "confirmed", "product": {"name_uk": "Patch", "curator_contacts": ["0979049727"]}}))

      code, output, error = run_cli(["requests", "get", "976"], api_env(server))

      assert_equal 0, code
      assert_empty error
      body = section(output, "curator")
      refute_nil body
      lines = body.not_nil!
      assert lines.any? { |line| line.strip.starts_with?("curator_contacts") && line.ends_with?("0979049727") }, "missing curator contacts:\n#{output}"
      refute lines.any?(&.includes?("["))
      refute_includes output, "curators_contact_info"
    end
  end

  def test_get_in_text_orders_contacts_for_pressman_before_curator_contacts
    with_server do |server|
      server.request_records << JSON.parse(%q({"id": 977, "state": "confirmed", "product": {"name_uk": "Patch", "contacts_for_pressman": "<div class=\"trix-content\">\n  <div>Telegram: @megazvezd</div>\n</div>\n", "curator_contacts": ["0979049727"]}}))

      code, output, error = run_cli(["requests", "get", "977"], api_env(server))

      assert_equal 0, code
      assert_empty error
      body = section(output, "curator")
      refute_nil body
      lines = body.not_nil!
      pressman_index = lines.index { |line| line.strip.starts_with?("contacts_for_pressman") }
      contacts_index = lines.index(&.strip.starts_with?("curator_contacts"))
      refute_nil pressman_index
      refute_nil contacts_index
      assert pressman_index.not_nil! < contacts_index.not_nil!
      assert lines[pressman_index.not_nil!].ends_with?("Telegram: @megazvezd")
      assert lines[contacts_index.not_nil!].ends_with?("0979049727")
      refute_includes output, "<div"
      refute_includes output, "trix-content"
      refute lines.any?(&.includes?("{"))
      refute lines.any?(&.includes?("["))
    end
  end

  def test_get_in_text_omits_the_curator_section_for_null_or_empty_curators_contact_info
    ["null", "[]"].each_with_index do |value, index|
      with_server do |server|
        id = 978 + index
        server.request_records << JSON.parse(%({"id": #{id}, "state": "confirmed", "curators_contact_info": #{value}}))

        code, output, error = run_cli(["requests", "get", "#{id}"], api_env(server))

        assert_equal 0, code, value
        assert_empty error, value
        assert_nil section(output, "curator"), "unexpected curator section for #{value}:\n#{output}"
        refute output.lines.any? { |line| line.rstrip == "curator" }, value
        refute_includes output, "curators_contact_info", value
        refute_includes output, "null", value
      end
    end
  end

  def test_get_in_json_keeps_curators_contact_info
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 980, "state": "confirmed", "contact": "tg:@volnov", "curators_contact_info": #{curators_contact_info_json}, "product": #{pressman_product_json}}))

      code, output, error = run_cli(["requests", "get", "980", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert parsed.as_h.has_key?("curators_contact_info")
      assert_includes output, "Вольнов"
      assert_includes output, "volnov"
      assert_includes output, "hmbvb"
      assert_includes output, "+380 93 933 5924"
      assert_includes output, "+38 093 494 43 62"
    end
  end

  def test_get_in_markdown_keeps_curators_contact_info_in_a_curator_cell
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 981, "state": "confirmed", "contact": "tg:@volnov", "curators_contact_info": #{curators_contact_info_json}, "product": #{pressman_product_json}}))

      code, output, error = run_cli(["requests", "get", "981", "--format=markdown"], api_env(server))
      lines = output.lines
      headings = lines[0].split('|')[1...-1].map(&.strip)
      cells = lines[2].split('|')[1...-1].map(&.strip)
      index = headings.index("curator") || headings.index("curators_contact_info")

      assert_equal 0, code
      assert_empty error
      refute_nil index, "missing curator column in:\n#{output}"
      assert headings.any?(&.includes?("curator"))
      assert_includes cells[index.not_nil!], "Вольнов"
      assert_includes cells[index.not_nil!], "volnov"
    end
  end

  def test_get_in_text_sanitizes_description_uk_and_ignores_description_en_and_legacy
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 990, "state": "confirmed", "description": "Legacy description", "description_uk": "<div>Опис&nbsp;деталей</div>", "description_en": "<p>English description</p>"}))

      code, output, error = run_cli(["requests", "get", "990"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal ["  Опис деталей"], section(output, "description")
      refute_includes output, "English description"
      refute_includes output, "Legacy description"
      refute_includes output, "description_uk"
      refute_includes output, "description_en"
      refute_includes output, "<div"
      refute_includes output, "&nbsp;"

      code, output, error = run_cli(["requests", "get", "990", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert_equal "<div>Опис&nbsp;деталей</div>", parsed["description_uk"].as_s
      assert_equal "<p>English description</p>", parsed["description_en"].as_s
      refute parsed.as_h.has_key?("description")

      code, output, error = run_cli(["requests", "get", "990", "--format=markdown"], api_env(server))
      lines = output.lines
      headings = lines[0].split('|')[1...-1].map(&.strip)
      cells = lines[2].split('|')[1...-1].map(&.strip)

      assert_equal 0, code
      assert_empty error
      refute_includes headings, "description"
      assert_equal "<div>Опис&nbsp;деталей</div>", cells[headings.index("description_uk").not_nil!]
    end
  end

  def test_get_in_text_falls_back_to_description_en_when_description_uk_is_blank_html
    [
      %("description_uk": "<p>&nbsp;</p>", "description_en": "<div>English&nbsp;text</div>"),
      %("description_en": "<div>English&nbsp;text</div>"),
    ].each_with_index do |fields, index|
      with_server do |server|
        id = 991 + index
        server.request_records << JSON.parse(%({"id": #{id}, "state": "confirmed", #{fields}}))

        code, output, error = run_cli(["requests", "get", "#{id}"], api_env(server))

        assert_equal 0, code, fields
        assert_empty error, fields
        assert_equal ["  English text"], section(output, "description"), fields
        refute_includes output, "<div"
        refute_includes output, "&nbsp;"
      end
    end
  end

  def test_get_in_text_omits_the_description_section_when_both_are_blank_or_missing
    [
      %("description_uk": "<div>&nbsp;</div>", "description_en": "<p></p>"),
      %("type": "print", "description": "Legacy"),
    ].each_with_index do |fields, index|
      with_server do |server|
        id = 993 + index
        server.request_records << JSON.parse(%({"id": #{id}, "state": "confirmed", #{fields}}))

        code, output, error = run_cli(["requests", "get", "#{id}"], api_env(server))

        assert_equal 0, code, fields
        assert_empty error, fields
        assert_nil section(output, "description"), "unexpected description section for #{fields}:\n#{output}"
        refute output.lines.any? { |line| line.rstrip == "description" }, fields
        refute_includes output, "Legacy", fields
        refute_includes output, "description_uk", fields
        refute_includes output, "description_en", fields
      end
    end
  end

  def test_get_in_text_renders_instruction_files_as_blocks
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 995, "state": "confirmed", "product": {"name_uk": "Patch", "pressman_instruction_files": [{"filename": "Як_покращити_якість_3D_друку_v07.pdf", "url": "https://example.org/files/instruction1.pdf"}, {"filename": "W94611_1.pdf", "url": "https://example.org/files/W94611_1.pdf"}]}}))

      code, output, error = run_cli(["requests", "get", "995"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal [
        "  - filename  Як_покращити_якість_3D_друку_v07.pdf",
        "    url       https://example.org/files/instruction1.pdf",
        "  - filename  W94611_1.pdf",
        "    url       https://example.org/files/W94611_1.pdf",
      ], section(output, "instructions")
      refute_includes output, "pressman_instruction_files"
      refute_includes output, "{"
      refute_includes output, "["
    end
  end

  def test_get_in_text_omits_instructions_when_missing_null_or_empty
    [
      %("product": {"name_uk": "Patch"}),
      %("product": {"name_uk": "Patch", "pressman_instruction_files": null}),
      %("product": {"name_uk": "Patch", "pressman_instruction_files": []}),
    ].each_with_index do |fields, index|
      with_server do |server|
        id = 996 + index
        server.request_records << JSON.parse(%({"id": #{id}, "state": "confirmed", #{fields}}))

        code, output, error = run_cli(["requests", "get", "#{id}"], api_env(server))

        assert_equal 0, code, fields
        assert_empty error, fields
        assert_nil section(output, "instructions"), "unexpected instructions section for #{fields}:\n#{output}"
        refute output.lines.any? { |line| line.rstrip == "instructions" }, fields
        refute_includes output, "pressman_instruction_files", fields
      end
    end
  end

  def test_get_in_text_accepts_audio_instruction_files
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 1000, "state": "confirmed", "product": {"name_uk": "Patch", "audio_instruction_file_for_pressman": "https://example.org/audio/one.mp3", "audio_pressman_instruction_file": "https://example.org/audio/two.mp3"}}))

      code, output, error = run_cli(["requests", "get", "1000"], api_env(server))

      assert_equal 0, code
      assert_empty error
      body = section(output, "instructions")
      refute_nil body, "missing instructions section:\n#{output}"
      lines = body.not_nil!
      assert_equal 2, lines.count(&.strip.starts_with?("- filename"))
      assert lines.any?(&.includes?("https://example.org/audio/one.mp3")), "missing first audio instruction:\n#{output}"
      assert lines.any?(&.includes?("https://example.org/audio/two.mp3")), "missing second audio instruction:\n#{output}"
      refute lines.any?(&.includes?("{"))
      refute lines.any?(&.includes?("["))
    end
  end

  def test_get_in_json_and_markdown_keep_instruction_files_and_audio_fields
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 1001, "state": "confirmed", "product": {"name_uk": "Patch", "pressman_instruction_files": [{"filename": "Як_покращити_якість_3D_друку_v07.pdf", "url": "https://example.org/files/instruction1.pdf"}, {"filename": "W94611_1.pdf", "url": "https://example.org/files/W94611_1.pdf"}], "audio_instruction_file_for_pressman": "https://example.org/audio/one.mp3"}}))

      code, output, error = run_cli(["requests", "get", "1001", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      refute_nil parsed
      assert_includes output, "pressman_instruction_files"
      assert_includes output, "audio_instruction_file_for_pressman"
      assert_includes output, "Як_покращити_якість_3D_друку_v07.pdf"
      assert_includes output, "https://example.org/files/instruction1.pdf"
      assert_includes output, "W94611_1.pdf"
      assert_includes output, "https://example.org/audio/one.mp3"

      code, output, error = run_cli(["requests", "get", "1001", "--format=markdown"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "pressman_instruction_files"
      assert_includes output, "audio_instruction_file_for_pressman"
      assert_includes output, "Як_покращити_якість_3D_друку_v07.pdf"
      assert_includes output, "https://example.org/files/instruction1.pdf"
      assert_includes output, "W94611_1.pdf"
      assert_includes output, "https://example.org/audio/one.mp3"
    end
  end

  def test_get_in_text_shows_variant_display_and_options_after_variant
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 1002, "state": "confirmed", "product": {"name_uk": "Заготовка"}, "product_variant": {"sku": "MEGA", "slug": "Standard", "options": [{"variant": "Детонатор", "variant_uk": "Детонатор", "variant_en": "", "value": "КД-8С", "value_uk": "КД-8С", "value_en": ""}]}}))

      code, output, error = run_cli(["requests", "get", "1002"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal [
        "  name     Заготовка",
        "  variant  MEGA (Детонатор: КД-8С)",
        "  options  Детонатор: КД-8С",
      ], section(output, "product")
      refute_includes output, "product_variant"
    end
  end

  def test_get_in_json_and_markdown_keep_options_after_variant
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 1003, "state": "confirmed", "product": {"name_uk": "Заготовка"}, "product_variant": {"sku": "MEGA", "slug": "Standard", "options": [{"variant": "Детонатор", "variant_uk": "Детонатор", "variant_en": "", "value": "КД-8С", "value_uk": "КД-8С", "value_en": ""}]}}))

      code, output, error = run_cli(["requests", "get", "1003", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert_equal "Детонатор: КД-8С", parsed["options"].as_s

      code, output, error = run_cli(["requests", "get", "1003", "--format=markdown"], api_env(server))
      lines = output.lines
      headings = lines[0].split('|')[1...-1].map(&.strip)
      cells = lines[2].split('|')[1...-1].map(&.strip)

      assert_equal 0, code
      assert_empty error
      assert_includes headings, "options"
      assert_equal "Детонатор: КД-8С", cells[headings.index("options").not_nil!]
    end
  end

  def test_get_in_text_shows_quality_check_only_when_not_passed
    [
      {fields: %("quality_check_passed": false), not_passed: true},
      {fields: %("quality_check_passed": "false"), not_passed: true},
      {fields: %("quality_check_passed": true), not_passed: false},
      {fields: %("quality_check_passed": "true"), not_passed: false},
    ].each_with_index do |entry, index|
      fields = entry[:fields]
      not_passed = entry[:not_passed]
      with_server do |server|
        id = 1005 + index
        server.request_records << JSON.parse(%({"id": #{id}, "state": "confirmed", #{fields}}))

        code, output, error = run_cli(["requests", "get", "#{id}"], api_env(server))

        assert_equal 0, code, fields
        assert_empty error, fields
        refute_includes output, "quality_check_passed", fields
        if not_passed
          assert_equal ["  not passed"], section(output, "quality_check"), fields
        else
          assert_nil section(output, "quality_check"), fields
          refute output.lines.any? { |line| line.rstrip == "quality_check" }, fields
        end
      end
    end
  end

  def test_get_in_json_and_markdown_keep_quality_check_passed
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 1009, "state": "confirmed", "quality_check_passed": false}))

      code, output, error = run_cli(["requests", "get", "1009", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert_equal "false", parsed["quality_check_passed"].as_s

      code, output, error = run_cli(["requests", "get", "1009", "--format=markdown"], api_env(server))
      lines = output.lines
      headings = lines[0].split('|')[1...-1].map(&.strip)
      cells = lines[2].split('|')[1...-1].map(&.strip)

      assert_equal 0, code
      assert_empty error
      assert_includes headings, "quality_check_passed"
      assert_equal "false", cells[headings.index("quality_check_passed").not_nil!]
    end
  end

  def test_get_in_text_orders_description_instructions_and_quality_check_sections
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 1010, "type": "print", "state": "confirmed", "quantity": 1, "product": {"name_uk": "Заготовка", "pressman_instruction_files": [{"filename": "instruction.pdf", "url": "https://example.org/instruction.pdf"}]}, "product_variant": {"sku": "MEGA", "slug": "Standard", "options": [{"variant": "Детонатор", "variant_uk": "Детонатор", "variant_en": "", "value": "КД-8С", "value_uk": "КД-8С", "value_en": ""}]}, "description_uk": "<p>Опис</p>", "curator": {"name": "Olena"}, "location": {"region": "Київська область"}, "print_details": {"supports": false}, "product_print_specs": [{"name": "Spec A", "quantity": 2}], "printed": 1, "quality_check_passed": false}))

      code, output, error = run_cli(["requests", "get", "1010"], api_env(server))

      assert_equal 0, code
      assert_empty error
      titles = ["product", "description", "instructions", "curator", "location", "print_details", "print_specs", "progress", "quality_check"]
      indexes = titles.map do |title|
        index = output.index("\n#{title}\n")
        assert index, "missing #{title} section in:\n#{output}"
        index.not_nil!
      end
      assert_equal indexes.sort, indexes
      assert_equal ["  Опис"], section(output, "description")
      assert_equal ["  not passed"], section(output, "quality_check")
    end
  end

  def test_get_in_json_keeps_sanitized_product_curator_contacts
    with_server do |server|
      server.request_records << JSON.parse(%q({"id": 1011, "state": "confirmed", "product": {"name_uk": "Patch", "contacts_for_pressman": "<div class=\"trix-content\">\n  <div>Telegram: @megazvezd</div>\n</div>\n", "curator_contacts": ["0979049727"]}}))

      code, output, error = run_cli(["requests", "get", "1011", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      refute_nil parsed
      assert_includes output, "contacts_for_pressman"
      assert_includes output, "curator_contacts"
      assert_includes output, "Telegram: @megazvezd"
      assert_includes output, "0979049727"
      refute_includes output, "<div"
      refute_includes output, "trix-content"
    end
  end

  def test_get_in_markdown_keeps_sanitized_product_curator_contacts
    with_server do |server|
      server.request_records << JSON.parse(%q({"id": 1012, "state": "confirmed", "product": {"name_uk": "Patch", "contacts_for_pressman": "<div class=\"trix-content\">\n  <div>Telegram: @megazvezd</div>\n</div>\n", "curator_contacts": ["0979049727"]}}))

      code, output, error = run_cli(["requests", "get", "1012", "--format=markdown"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "contacts_for_pressman"
      assert_includes output, "curator_contacts"
      assert_includes output, "Telegram: @megazvezd"
      assert_includes output, "0979049727"
      refute_includes output, "<div"
      refute_includes output, "trix-content"
    end
  end

  def test_get_in_text_joins_usable_curator_roles_skipping_null_and_blank_entries
    [
      {roles: %(["curator", null]), expected: "curator"},
      {roles: %(["curator", null, "", "pressman"]), expected: "curator, pressman"},
    ].each_with_index do |entry, index|
      roles = entry[:roles]
      expected = entry[:expected]
      with_server do |server|
        id = 1013 + index
        server.request_records << JSON.parse(%({"id": #{id}, "state": "confirmed", "curator": {"name": "Olena", "roles": #{roles}}}))

        code, output, error = run_cli(["requests", "get", "#{id}"], api_env(server))

        assert_equal 0, code, roles
        assert_empty error, roles
        body = section(output, "curator")
        refute_nil body, "missing curator section for #{roles}:\n#{output}"
        lines = body.not_nil!
        assert lines.any? { |line| line.strip.split(/\s+/, 2) == ["roles", expected] }, "expected roles #{expected} for #{roles} in:\n#{output}"
        refute lines.any?(&.includes?("roles.1")), roles
      end
    end
  end

  def test_get_in_text_keeps_product_print_specs_and_progress_when_a_curator_is_added
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 940, "type": "print", "state": "confirmed", "quantity": 1, "product": {"name_uk": "Tourniquet"}, "product_print_specs": [{"name": "Spec A", "quantity": 2}], "printed": 1, "reserved": 2, "shipped": 3, "created_at": "2026-12-20T10:00:00Z"}))
      server.request_records << JSON.parse(%({"id": 941, "type": "print", "state": "confirmed", "quantity": 1, "product": {"name_uk": "Tourniquet"}, "product_print_specs": [{"name": "Spec A", "quantity": 2}], "printed": 1, "reserved": 2, "shipped": 3, "curator": {"name": "Olena"}, "created_at": "2026-12-20T10:00:00Z"}))

      code, plain, error = run_cli(["requests", "get", "940"], api_env(server))

      assert_equal 0, code
      assert_empty error

      code, curated, error = run_cli(["requests", "get", "941"], api_env(server))

      assert_equal 0, code
      assert_empty error
      ["product", "print_specs", "progress"].each do |title|
        refute_nil section(plain, title), "missing #{title} section in:\n#{plain}"
        assert_equal section(plain, title), section(curated, title), title
      end
      refute_nil section(curated, "curator")
    end
  end

  def test_get_in_text_renders_stl_file_lines_for_print_specs
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 1060, "type": "print", "state": "confirmed", "quantity": 1, "product": {"name_uk": "Tourniquet"}, "created_at": "2026-12-01T10:00:00Z"}))
      server.request_print_spec_records["1060"] = JSON.parse(stl_print_specs_json).as_a

      code, output, error = run_cli(["requests", "get", "1060"], api_env(server))

      assert_equal 0, code
      assert_empty error
      body = section(output, "print_specs")
      refute_nil body, "missing print_specs section:\n#{output}"
      lines = body.not_nil!
      [
        "stl_filename: model-a.stl",
        "stl_file_url: https://example.org/model-a.stl",
        "stl_filename: model-b.stl",
        "stl_file_url: https://example.org/model-b.stl",
      ].each do |expected|
        assert lines.any? { |line| line.strip == expected }, "missing #{expected.inspect} in:\n#{output}"
      end
      assert lines.any?(&.includes?("Spec A"))
      assert lines.any?(&.includes?("Spec B"))
      assert lines.any?(&.strip.starts_with?("quantity: 2"))
      assert lines.any?(&.strip.starts_with?("quantity: 3"))
      assert lines.any? { |line| line.strip == "print_details:" }
      refute lines.any?(&.includes?("{"))
      refute lines.any?(&.includes?("["))
    end
  end

  def test_get_in_json_and_markdown_keep_stl_files_for_print_specs
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 1061, "type": "print", "state": "confirmed", "quantity": 1, "product": {"name_uk": "Tourniquet"}, "created_at": "2026-12-01T10:00:00Z"}))
      server.request_print_spec_records["1061"] = JSON.parse(stl_print_specs_json).as_a

      code, output, error = run_cli(["requests", "get", "1061", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert parsed.as_h.has_key?("stl_files"), "missing stl_files key:\n#{output}"
      assert_includes output, "model-a.stl"
      assert_includes output, "https://example.org/model-a.stl"
      assert_includes output, "model-b.stl"
      assert_includes output, "https://example.org/model-b.stl"

      code, output, error = run_cli(["requests", "get", "1061", "--format=markdown"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "stl_files"
      assert_includes output, "model-a.stl"
      assert_includes output, "https://example.org/model-a.stl"
      assert_includes output, "model-b.stl"
      assert_includes output, "https://example.org/model-b.stl"
    end
  end

  def test_get_in_all_formats_omit_stl_files_when_print_specs_have_none
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 1062, "type": "print", "state": "confirmed", "quantity": 1, "product": {"name_uk": "Tourniquet"}, "created_at": "2026-12-01T10:00:00Z"}))
      server.request_print_spec_records["1062"] = JSON.parse(plain_print_specs_json).as_a

      code, output, error = run_cli(["requests", "get", "1062", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      refute parsed.as_h.has_key?("stl_files")

      code, output, error = run_cli(["requests", "get", "1062", "--format=markdown"], api_env(server))

      assert_equal 0, code
      assert_empty error
      refute_includes output, "stl_files"

      code, output, error = run_cli(["requests", "get", "1062"], api_env(server))

      assert_equal 0, code
      assert_empty error
      refute_includes output, "stl_files"
      refute_includes output, "stl_filename"
      assert_includes output, "Plain Spec"
    end
  end

  def test_get_in_text_decodes_html_entities_in_description
    with_server do |server|
      server.request_records << JSON.parse(%q({"id": 1080, "state": "confirmed", "description_uk": "<p>Fish &amp; Chips &lt;3 &quot;quoted&quot; &#39;x&#39;</p>"}))

      code, output, error = run_cli(["requests", "get", "1080"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal ["  Fish & Chips <3 \"quoted\" 'x'"], section(output, "description")
      refute_includes output, "&amp;"
      refute_includes output, "&lt;"
      refute_includes output, "&quot;"
      refute_includes output, "&#39;"
      refute_includes output, "<p>"
    end
  end

  def test_get_in_text_strips_html_and_decodes_entities_in_curator_fields
    with_server do |server|
      server.request_records << JSON.parse(%q({"id": 1081, "state": "confirmed", "curator": {"name": "<b>Olena</b>", "notes": "<p>Hello &amp; bye</p>"}}))

      code, output, error = run_cli(["requests", "get", "1081"], api_env(server))

      assert_equal 0, code
      assert_empty error
      body = section(output, "curator")
      refute_nil body, "missing curator section:\n#{output}"
      values = {} of String => String
      body.not_nil!.each do |line|
        pair = line.strip.split(/\s+/, 2)
        values[pair[0]] = pair[1]? || ""
      end
      assert_equal "Olena", values["name"]
      assert_equal "Hello & bye", values["notes"]
      refute_includes output, "<b>"
      refute_includes output, "<p>"
      refute_includes output, "&amp;"
    end
  end

  def test_get_in_text_strips_html_and_decodes_entities_in_product_contacts_for_pressman
    with_server do |server|
      server.request_records << JSON.parse(%q({"id": 1082, "state": "confirmed", "product": {"name_uk": "Patch", "contacts_for_pressman": "<div>Fish &amp; Chips</div>"}}))

      code, output, error = run_cli(["requests", "get", "1082"], api_env(server))

      assert_equal 0, code
      assert_empty error
      body = section(output, "curator")
      refute_nil body, "missing curator section:\n#{output}"
      lines = body.not_nil!
      assert lines.any? { |line| line.strip.split(/\s+/, 2) == ["contacts_for_pressman", "Fish & Chips"] }, "missing sanitized pressman contacts:\n#{output}"
      refute_includes output, "&amp;"
      refute_includes output, "<div>"
    end
  end

  def test_get_in_json_and_markdown_keep_options_immediately_after_product_variant
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 1083, "state": "confirmed", "product": {"name_uk": "Заготовка"}, "product_variant": {"sku": "MEGA", "slug": "Standard", "options": [{"variant": "Детонатор", "variant_uk": "Детонатор", "variant_en": "", "value": "КД-8С", "value_uk": "КД-8С", "value_en": ""}]}}))

      code, output, error = run_cli(["requests", "get", "1083", "--format=json"], api_env(server))
      parsed = JSON.parse(output)
      keys = parsed.as_h.keys

      assert_equal 0, code
      assert_empty error
      assert_equal keys.index("product_variant").not_nil! + 1, keys.index("options").not_nil!
      assert_equal "Детонатор: КД-8С", parsed["options"].as_s

      code, output, error = run_cli(["requests", "get", "1083", "--format=markdown"], api_env(server))
      headings = output.lines[0].split('|')[1...-1].map(&.strip)

      assert_equal 0, code
      assert_empty error
      assert_equal headings.index("product_variant").not_nil! + 1, headings.index("options").not_nil!
    end
  end

  def test_get_renders_an_stl_only_print_spec_without_name_or_id
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 1084, "type": "print", "state": "confirmed", "quantity": 1, "product": {"name_uk": "Tourniquet"}, "created_at": "2026-12-01T10:00:00Z"}))
      server.request_print_spec_records["1084"] = JSON.parse(%q([{"quantity": 1, "stl_filename": "unnamed.stl", "stl_file_url": "https://example.org/unnamed.stl"}])).as_a

      code, output, error = run_cli(["requests", "get", "1084"], api_env(server))
      body = section(output, "print_specs")

      assert_equal 0, code
      assert_empty error
      refute_nil body, "missing print_specs section:\n#{output}"
      lines = body.not_nil!
      assert lines.any?(&.strip.==("stl_filename: unnamed.stl")), "missing stl filename:\n#{output}"
      assert lines.any?(&.strip.==("stl_file_url: https://example.org/unnamed.stl")), "missing stl url:\n#{output}"
      refute lines.any?(&.includes?("{"))
      refute lines.any?(&.includes?("["))

      code, output, error = run_cli(["requests", "get", "1084", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert parsed.as_h.has_key?("stl_files"), "missing stl_files key:\n#{output}"
      assert_includes output, "unnamed.stl"
      assert_includes output, "https://example.org/unnamed.stl"

      code, output, error = run_cli(["requests", "get", "1084", "--format=markdown"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "stl_files"
      assert_includes output, "unnamed.stl"
      assert_includes output, "https://example.org/unnamed.stl"
    end
  end

  def test_get_accepts_a_scalar_instruction_file_url_and_keeps_raw_instruction_fields
    with_server do |server|
      server.request_records << JSON.parse(%q({"id": 1085, "state": "confirmed", "product": {"name_uk": "Patch", "pressman_instruction_files": ["https://example.org/a.pdf", {"filename": "x.pdf", "url": "https://example.org/x.pdf"}]}}))

      code, output, error = run_cli(["requests", "get", "1085"], api_env(server))

      assert_equal 0, code
      assert_empty error
      body = section(output, "instructions")
      refute_nil body, "missing instructions section:\n#{output}"
      lines = body.not_nil!
      assert_equal 2, lines.count(&.strip.starts_with?("- filename"))
      assert lines.any?(&.includes?("https://example.org/a.pdf")), "missing scalar instruction URL:\n#{output}"
      assert lines.any?(&.includes?("x.pdf")), "missing object instruction filename:\n#{output}"
      assert lines.any?(&.includes?("https://example.org/x.pdf")), "missing object instruction URL:\n#{output}"
      refute lines.any?(&.includes?("{"))
      refute lines.any?(&.includes?("["))

      code, output, error = run_cli(["requests", "get", "1085", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert parsed.as_h.has_key?("pressman_instruction_files")
      assert_includes output, "https://example.org/a.pdf"
      assert_includes output, "x.pdf"
      assert_includes output, "https://example.org/x.pdf"

      code, output, error = run_cli(["requests", "get", "1085", "--format=markdown"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "pressman_instruction_files"
      assert_includes output, "https://example.org/a.pdf"
      assert_includes output, "x.pdf"
      assert_includes output, "https://example.org/x.pdf"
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
