require "http/server"
require "json"
require "minitest/autorun"
require "socket"
require "uri"

require "../../cli"
require "../test_helper"

# :nodoc:
class CLICommandsPrintersTest < Minitest::Test
  include Drar::CLI::TestHelper

  RESET  = "\e[0m"
  ACCENT = "\e[1;36m"

  def no_env : Hash(String, String)
    Hash(String, String).new
  end

  def login_args : Array(String)
    ["auth", "login", "--client-id=#{Drar::Fake::Server::CLIENT_ID}"]
  end

  # An in-process server answering every request with *body* and *status*, for
  # response shapes the fake printer endpoint cannot produce.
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

  def test_list_writes_one_aligned_row_per_printer
    with_server do |server|
      code, output, error = run_cli(["printers", "list"], api_env(server))

      expected = <<-TEXT
        Showing 2 of 2 printers
        ID  NAME         MODEL  MANUFACTURER  TYPE  SIZE         STATUS
        --  -----------  -----  ------------  ----  -----------  -----------
        7   Workshop     MK4    Prusa         FDM   250x210x220  working
        9   Elegoo Mars  Other                SLA   120x68x150   maintenance
        TEXT

      assert_equal 0, code
      assert_equal "#{expected}\n", output
      assert_empty error
    end
  end

  def test_list_in_color_styles_reference_columns
    with_server do |server|
      code, output, error = run_cli(["printers", "list", "--color"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "#{ACCENT}7#{RESET}   Workshop     #{ACCENT}MK4#{RESET}    #{ACCENT}Prusa#{RESET}"
      assert_includes output, "#{ACCENT}9#{RESET}   Elegoo Mars  #{ACCENT}Other#{RESET}"
      refute_includes output, "#{ACCENT}Workshop#{RESET}"
      refute_includes output, "#{ACCENT}FDM#{RESET}"
    end
  end

  def test_list_plain_output_has_no_ansi_escapes
    with_server do |server|
      code, output, error = run_cli(["printers", "list", "--no-color"], api_env(server))

      assert_equal 0, code
      assert_empty error
      refute_includes output, "\e["
      assert_includes output, "MODEL  MANUFACTURER"
    end
  end

  def test_list_in_json_is_an_array_of_printer_objects
    with_server do |server|
      code, output, error = run_cli(["printers", "list", "--format=json"], api_env(server))
      parsed = JSON.parse(output).as_a

      assert_equal 0, code
      assert_empty error
      assert_equal 2, parsed.size
      assert_equal %w[id name model manufacturer type size status], parsed[0].as_h.keys

      assert_equal "7", parsed[0]["id"].as_s
      assert_equal "MK4", parsed[0]["model"].as_s
      assert_equal "250x210x220", parsed[0]["size"].as_s
      assert_equal "FDM", parsed[0]["type"].as_s
      assert_equal "working", parsed[0]["status"].as_s
      assert_equal "9", parsed[1]["id"].as_s
      assert_equal "Other", parsed[1]["model"].as_s
      assert_equal "Elegoo Mars", parsed[1]["name"].as_s
      assert_equal "120x68x150", parsed[1]["size"].as_s
      assert_equal "SLA", parsed[1]["type"].as_s
      assert_equal "maintenance", parsed[1]["status"].as_s
    end
  end

  def test_list_in_markdown_is_a_table
    with_server do |server|
      code, output, error = run_cli(["printers", "list", "--format=markdown"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "| id  | name        | model | manufacturer | type | size        | status      |"
    end
  end

  def test_an_empty_list_says_no_records_in_text_and_is_empty_json
    with_server do |server|
      server.printer_records.clear

      code, output, error = run_cli(["printers", "list"], api_env(server))

      assert_equal 0, code
      assert_equal "Showing 0 of 0 printers\nNo records.\n", output
      assert_empty error

      code, output, error = run_cli(["printers", "list", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_equal "[]\n", output
      assert_empty error
    end
  end

  def test_list_gets_the_printers_with_the_bearer_token
    with_server do |server|
      code, _output, error = run_cli(["printers", "list"], api_env(server))

      assert_equal 0, code
      assert_empty error

      call = server.calls.last
      assert_equal "GET", call.method
      assert_equal Drar::Client::USER_PRINTERS_PATH, call.path
      assert_equal "Bearer #{server.access_token}", call.headers["Authorization"]?
    end
  end

  def test_list_makes_one_call_with_page_and_per_page
    with_server do |server|
      code, _output, error = run_cli(["printers", "list"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal 1, server.calls.size
      assert_equal Drar::Client::USER_PRINTERS_PATH, server.calls.last.path
      assert_equal "page=1&per_page=30", server.calls.last.query
    end
  end

  def test_list_help_documents_limit_without_page_flag
    code, output, error = run_cli(["printers", "list", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    refute_includes output, "--page"

    limit_line = output.lines.find(&.includes?("--limit=N"))
    assert limit_line, "the help does not list --limit=N"
    assert_includes limit_line.not_nil!, "default 30"
    assert_includes limit_line.not_nil!, "max 100"
    assert_match /paginate/i, limit_line.not_nil!
    refute_includes output, "--per-page"
  end

  def test_list_accepts_limit_flag
    with_server do |server|
      code, output, error = run_cli(
        ["printers", "list", "--limit=1", "--format=json"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal ["7"], listed_ids(output)
      assert_equal "page=1&per_page=1", server.calls.last.query
    end
  end

  def test_list_refuses_per_page_flag
    with_server do |server|
      code, output, error = run_cli(["printers", "list", "--per-page=2"], api_env(server))

      assert_equal 2, code
      assert_empty output
      assert_includes error, "--per-page"
      assert_empty server.calls
    end
  end

  def test_list_help_lists_web
    code, output, error = run_cli(["printers", "list", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "--web"
  end

  def test_list_help_shows_the_marten_sort_example
    code, output, error = run_cli(["printers", "list", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "drarctl printers list --sort=-name --limit=10"
    refute_includes output, "--sort=\"name desc\""
  end

  def test_list_web_prints_the_printers_url_without_calling_the_api
    with_server do |server|
      code, output, error = run_cli(["printers", "list", "--web"], api_env(server))

      assert_equal 0, code
      assert_equal "https://app.drukarmy.org.ua/profile/equipment/printers\n", output
      assert_empty error
      assert_empty server.calls
    end
  end

  def test_a_refused_request_on_a_valid_token_is_not_refreshed
    with_server do |server|
      stale = server.access_token
      session = Drar::Session.new(
        access_token: stale,
        refresh_token: server.refresh_token,
        expires_at: Time.utc + 1.minute,
        client_id: Drar::Fake::Server::CLIENT_ID,
      )
      server.rotate_access_token!

      code, output, error = run_cli(["printers", "list"], signed_out_env(server), session: session)

      assert_equal 4, code
      assert_empty output
      assert_match "refused the credentials", error
      assert_equal 0, server.calls.count { |call| call.path == Drar::Client::TOKEN_PATH }
      assert_equal Drar::Client::USER_PRINTERS_PATH, server.calls.last.path
    end
  end

  def test_client_printers_returns_a_page_of_printers
    Drar::Fake::Server.run do |server|
      page = server.client.printers

      assert_equal 1, page.page
      assert_equal 2, page.records.size
      assert_equal 2, page.total_count
      assert_equal 1, page.total_pages
      assert_equal 7, page.records.first["id"].as_i
      assert_equal "Prusa MK4", page.records.first["name"].as_s
      assert_equal Drar::Client::USER_PRINTERS_PATH, server.calls.last.path
      assert_equal "page=1&per_page=30", server.calls.last.query
    end
  end

  def test_client_printers_sends_page_per_page_and_filters
    Drar::Fake::Server.run do |server|
      page = server.client.printers(page: 2, per_page: 1, filters: {"status" => "maintenance"})

      assert_equal 2, page.page
      assert_equal 1, page.records.size
      assert_equal 2, page.total_count
      assert_equal 2, page.total_pages
      assert_equal 9, page.records.first["id"].as_i
      assert_equal "maintenance", page.records.first["status"].as_s

      params = URI::Params.parse(server.calls.last.query || "")
      assert_equal "2", params["page"]
      assert_equal "1", params["per_page"]
      assert_equal "maintenance", params["status"]
    end
  end

  def test_client_printers_filters_by_printer_type_names_like_the_api
    Drar::Fake::Server.run do |server|
      assert_printer_type_filters(server, fdm: "7", sla: "9")

      # The real API returns type names, and created records store strings.
      server.printer_records.clear
      server.printer_records << JSON.parse(%({"id": 11, "name": "String FDM", "status": "working", "printer_type": "FDM"}))
      server.printer_records << JSON.parse(%({"id": 12, "name": "String SLA", "status": "working", "printer_type": "SLA"}))

      assert_printer_type_filters(server, fdm: "11", sla: "12")
    end
  end

  # Asserts the fake's printer_type filter follows the API contract, given the
  # ids of the FDM and SLA records the server holds in that order.
  private def assert_printer_type_filters(server : Drar::Fake::Server, *, fdm : String, sla : String) : Nil
    {
      "SLA"       => [sla],
      "sla"       => [sla],
      "FDM"       => [fdm],
      "fdm"       => [fdm],
      "FDM,SLA"   => [fdm, sla],
      "SLA,bogus" => [sla],
    }.each do |value, expected|
      page = server.client.printers(filters: {"printer_type" => value})

      assert_equal expected.size, page.total_count, value
      assert_equal expected, page.records.map(&.["id"].as_i.to_s), value
    end

    # Numeric values and unknown names are dropped; nothing left matches none.
    ["1", "0", "0,1", "bogus"].each do |value|
      page = server.client.printers(filters: {"printer_type" => value})

      assert_equal 0, page.total_count, value
      assert_empty page.records, value
    end

    page = server.client.printers(filters: {"printer_type" => ""})

    assert_equal 2, page.total_count
    assert_equal [fdm, sla], page.records.map(&.["id"].as_i.to_s)

    # `type` is not a printer filter: the API ignores it.
    page = server.client.printers(filters: {"type" => "SLA"})

    assert_equal 2, page.total_count
    assert_equal [fdm, sla], page.records.map(&.["id"].as_i.to_s)
  end

  def test_client_printers_returns_an_empty_page_when_there_are_none
    Drar::Fake::Server.run do |server|
      server.printer_records.clear
      page = server.client.printers

      assert_empty page.records
      assert_equal 0, page.total_count
      assert_equal 0, page.total_pages
      assert_equal 1, page.page
      assert_equal "page=1&per_page=30", server.calls.last.query
    end
  end

  def test_client_printers_treats_a_missing_or_unknown_envelope_as_an_empty_page
    [%({}), %({"printers":[]})].each do |body|
      with_json_stub(body) do |url|
        client = Drar::Client.new(url, Drar::Session.new(access_token: "some-token"))
        page = client.printers

        assert_empty page.records
        assert_equal 0, page.total_count
        assert_equal 0, page.total_pages
        assert_equal 1, page.page
      end
    end
  end

  def test_client_printers_accepts_a_bare_array
    with_json_stub(%([{"id":7,"name":"Legacy"}])) do |url|
      client = Drar::Client.new(url, Drar::Session.new(access_token: "some-token"))
      page = client.printers

      assert_equal 1, page.records.size
      assert_equal 1, page.total_count
      assert_equal 1, page.total_pages
      assert_equal 7, page.records.first["id"].as_i
    end
  end

  def test_client_printers_refuses_a_body_that_is_not_json
    with_json_stub("not json") do |url|
      client = Drar::Client.new(url, Drar::Session.new(access_token: "some-token"))

      error = assert_raises(Drar::Error) { client.printers }

      assert_match "no printer list", error.message.to_s
    end
  end

  def test_list_takes_no_arguments
    code, output, error = run_cli(["printers", "list", "1"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match "printers list takes no arguments", error
  end

  def test_the_program_help_lists_printers
    code, output, error = run_cli(["--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "printers:"
    assert_includes output, "List the printers registered on the account"
  end

  def test_the_resource_help_lists_the_list_action
    code, output, error = run_cli(["printers", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "USAGE"
    assert_includes output, "  drarctl printers <command> [flags]"
    assert_includes output, "list:"
    assert_includes output, "List the printers registered on the account"
  end

  def test_the_default_scope_includes_printers_and_login_sends_it
    assert_includes Drar::DEFAULT_SCOPE, "read:printers"

    with_server do |server|
      code, _output, _error = run_cli(login_args, signed_out_env(server))

      assert_equal 0, code

      call = server.calls.find { |candidate| candidate.path == Drar::Client::DEVICE_CODE_PATH }.not_nil!
      assert_equal Drar::DEFAULT_SCOPE, call.form["scope"]
      assert_includes call.form["scope"], "read:printers"
    end
  end

  # The flags `printers create` requires when --model is absent, and a valid
  # value for each.
  ALWAYS_REQUIRED_CREATE_FLAGS = [
    {"x-size", "250"},
    {"y-size", "210"},
    {"z-size", "220"},
    {"type", "FDM"},
    {"manufacturer", "1"},
  ]

  # Every flag `printers create` requires when --model is absent, and a valid
  # value for each.
  REQUIRED_CREATE_FLAGS = [
    {"name", "Prusa MK4"},
  ] + ALWAYS_REQUIRED_CREATE_FLAGS

  # Runs `printers create` with every required flag and the values in
  # *replacements*, with optional flags in *replacements* appended.
  private def create_args(
    replacements : Hash(String, String) = Hash(String, String).new,
  ) : Array(String)
    args = ["printers", "create"]
    REQUIRED_CREATE_FLAGS.each do |flag, value|
      args << "--#{flag}=#{replacements.fetch(flag, value)}"
    end
    replacements.each do |flag, value|
      next if REQUIRED_CREATE_FLAGS.any? { |name, _| name == flag }
      args << "--#{flag}=#{value}"
    end
    args
  end

  # Runs `printers create` with every required flag except the *missing* ones.
  private def create_args_without(*missing : String) : Array(String)
    args = ["printers", "create"]
    REQUIRED_CREATE_FLAGS.each do |flag, value|
      next if missing.includes?(flag)
      args << "--#{flag}=#{value}"
    end
    args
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

  # Asserts *args* fail as a usage error whose whole message is exactly
  # *message*, before signing in or calling the API.
  private def assert_create_usage_exactly(args : Array(String), message : String) : Nil
    with_server do |server|
      code, output, error = run_cli(args, signed_out_env(server))

      assert_equal 2, code
      assert_empty output
      assert_equal "drarctl: #{message}\n", error
      assert_empty server.calls
    end
  end

  # Asserts *body* carries exactly the ten keys a model-backed
  # `printers create` sends.
  private def assert_printer_payload_keys(body : JSON::Any) : Nil
    assert_equal %w[
      custom_name filament_size_id image_url name printer_manufacturer_id
      printer_model_id printer_type x_size y_size z_size
    ], body.as_h.keys.sort!
  end

  # Asserts *body* has *field* set to JSON null.
  private def assert_json_null(body : JSON::Any, field : String) : Nil
    assert body.as_h.has_key?(field), "#{field} is missing from the payload"
    assert_nil body[field].raw, "#{field} should be null"
  end

  def test_create_sends_a_post_with_the_provided_fields
    with_server do |server|
      code, output, error = run_cli(create_args, api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_match /id\s+10/, output

      call = server.calls.last
      assert_equal "POST", call.method
      assert_equal Drar::Client::USER_PRINTERS_PATH, call.path

      body = JSON.parse(call.body.not_nil!)
      assert_equal "Prusa MK4", body["name"].as_s
      assert_equal "Prusa MK4", body["custom_name"].as_s
      assert_equal "FDM", body["printer_type"].as_s
      assert_equal 250, body["x_size"].as_i
      assert_equal 210, body["y_size"].as_i
      assert_equal 220, body["z_size"].as_i
      assert_equal 1, body["printer_manufacturer_id"].as_i
    end
  end

  def test_create_requires_every_required_flag_before_the_api_call
    REQUIRED_CREATE_FLAGS.each do |flag, _value|
      assert_create_usage_exactly(create_args_without(flag), "printers create needs --#{flag}")
    end
  end

  def test_create_reports_every_missing_required_flag_at_once
    assert_create_usage_exactly(
      ["printers", "create"],
      "printers create needs --name, --x-size, --y-size, --z-size, --type, --manufacturer",
    )
  end

  def test_create_reports_missing_required_flags_in_the_documented_order
    [
      {
        ["--name=Prusa MK4"],
        "printers create needs --x-size, --y-size, --z-size, --type, --manufacturer",
      },
      {
        ["--name=Prusa MK4", "--x-size=250", "--type=FDM"],
        "printers create needs --y-size, --z-size, --manufacturer",
      },
      {
        ["--y-size=210", "--manufacturer=1"],
        "printers create needs --name, --x-size, --z-size, --type",
      },
    ].each do |flags, message|
      assert_create_usage_exactly(["printers", "create"] + flags, message)
    end
  end

  def test_create_with_only_a_model_succeeds_and_sends_the_full_model_payload
    with_server do |server|
      code, output, error = run_cli(["printers", "create", "--model=10"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_match /id\s+10/, output

      call = server.calls.last
      assert_equal "POST", call.method
      assert_equal "/api/user_printers", call.path

      body = JSON.parse(call.body.not_nil!)
      assert_printer_payload_keys(body)
      assert_equal 10, body["printer_model_id"].as_i
      assert_equal "MK4", body["name"].as_s
      assert_equal "FDM", body["printer_type"].as_s
      assert_equal 250, body["x_size"].as_i
      assert_equal 210, body["y_size"].as_i
      assert_equal 220, body["z_size"].as_i
      assert_equal 1, body["filament_size_id"].as_i
      assert_equal 1, body["printer_manufacturer_id"].as_i
      assert_json_null(body, "custom_name")
      assert_json_null(body, "image_url")
    end
  end

  def test_create_resolves_a_model_name_to_its_id
    with_server do |server|
      code, _output, error = run_cli(create_args_without("name") + ["--model=MK4"], api_env(server))

      assert_equal 0, code
      assert_empty error
      body = JSON.parse(server.calls.last.body.not_nil!)
      assert_equal 10, body["printer_model_id"].as_i
    end
  end

  def test_create_matches_a_model_name_ignoring_case
    with_server do |server|
      code, _output, error = run_cli(["printers", "create", "--model=mk4"], api_env(server))

      assert_equal 0, code
      assert_empty error
      body = JSON.parse(server.calls.last.body.not_nil!)
      assert_equal 10, body["printer_model_id"].as_i
    end
  end

  def test_create_copies_a_catalog_model_with_an_image_and_nested_relations
    with_server do |server|
      server.printer_model_records.clear
      server.printer_model_records << JSON.parse({
        "id"                   => 21,
        "name"                 => "Mars 4",
        "printer_type"         => "SLA",
        "x_size"               => 153,
        "y_size"               => 77,
        "z_size"               => 175,
        "printer_manufacturer" => {"id" => 2, "name" => "Elegoo"},
        "filament_size"        => {"id" => 5, "name" => "2.85"},
        "image_url"            => "https://example.test/mars-4.png",
      }.to_json)

      code, _output, error = run_cli(["printers", "create", "--model=21"], api_env(server))

      assert_equal 0, code
      assert_empty error
      body = JSON.parse(server.calls.last.body.not_nil!)
      assert_printer_payload_keys(body)
      assert_equal 21, body["printer_model_id"].as_i
      assert_equal "Mars 4", body["name"].as_s
      assert_equal "SLA", body["printer_type"].as_s
      assert_equal 153, body["x_size"].as_i
      assert_equal 77, body["y_size"].as_i
      assert_equal 175, body["z_size"].as_i
      assert_equal 2, body["printer_manufacturer_id"].as_i
      assert_equal 5, body["filament_size_id"].as_i
      assert_equal "https://example.test/mars-4.png", body["image_url"].as_s
      assert_json_null(body, "custom_name")
    end
  end

  def test_create_reads_flat_manufacturer_and_filament_ids_from_a_model
    with_server do |server|
      server.printer_model_records.clear
      server.printer_model_records << JSON.parse({
        "id"                      => 22,
        "name"                    => "Flat Model",
        "printer_type"            => "FDM",
        "x_size"                  => 300,
        "y_size"                  => 301,
        "z_size"                  => 302,
        "printer_manufacturer_id" => 7,
        "filament_size_id"        => 8,
      }.to_json)

      code, _output, error = run_cli(["printers", "create", "--model=22"], api_env(server))

      assert_equal 0, code
      assert_empty error
      body = JSON.parse(server.calls.last.body.not_nil!)
      assert_printer_payload_keys(body)
      assert_equal 22, body["printer_model_id"].as_i
      assert_equal "Flat Model", body["name"].as_s
      assert_equal "FDM", body["printer_type"].as_s
      assert_equal 300, body["x_size"].as_i
      assert_equal 301, body["y_size"].as_i
      assert_equal 302, body["z_size"].as_i
      assert_equal 7, body["printer_manufacturer_id"].as_i
      assert_equal 8, body["filament_size_id"].as_i
      assert_json_null(body, "custom_name")
      assert_json_null(body, "image_url")
    end
  end

  def test_create_fills_missing_model_fields_with_frontend_defaults
    with_server do |server|
      server.printer_model_records.clear
      server.printer_model_records << JSON.parse(%({"id": 12}))

      code, _output, error = run_cli(["printers", "create", "--model=12"], api_env(server))

      assert_equal 0, code
      assert_empty error
      body = JSON.parse(server.calls.last.body.not_nil!)
      assert_printer_payload_keys(body)
      assert_equal 12, body["printer_model_id"].as_i
      assert_equal "", body["name"].as_s
      assert_equal "FDM", body["printer_type"].as_s
      assert_equal 0, body["x_size"].as_i
      assert_equal 0, body["y_size"].as_i
      assert_equal 0, body["z_size"].as_i
      assert_equal 0, body["filament_size_id"].as_i
      assert_equal 0, body["printer_manufacturer_id"].as_i
      assert_json_null(body, "custom_name")
      assert_json_null(body, "image_url")
    end
  end

  def test_create_sends_null_for_a_model_whose_image_url_is_null
    with_server do |server|
      server.printer_model_records.clear
      server.printer_model_records << JSON.parse({
        "id"                      => 13,
        "name"                    => "Null Image",
        "printer_type"            => "FDM",
        "x_size"                  => 10,
        "y_size"                  => 20,
        "z_size"                  => 30,
        "printer_manufacturer_id" => 1,
        "filament_size_id"        => 2,
        "image_url"               => nil,
      }.to_json)

      code, _output, error = run_cli(["printers", "create", "--model=13"], api_env(server))

      assert_equal 0, code
      assert_empty error
      body = JSON.parse(server.calls.last.body.not_nil!)
      assert_printer_payload_keys(body)
      assert_json_null(body, "image_url")
    end
  end

  def test_create_sends_null_for_a_model_whose_image_url_is_blank
    with_server do |server|
      server.printer_model_records.clear
      server.printer_model_records << JSON.parse({
        "id"                      => 14,
        "name"                    => "Blank Image",
        "printer_type"            => "FDM",
        "x_size"                  => 10,
        "y_size"                  => 20,
        "z_size"                  => 30,
        "printer_manufacturer_id" => 1,
        "filament_size_id"        => 2,
        "image_url"               => "",
      }.to_json)

      code, _output, error = run_cli(["printers", "create", "--model=14"], api_env(server))

      assert_equal 0, code
      assert_empty error
      body = JSON.parse(server.calls.last.body.not_nil!)
      assert_printer_payload_keys(body)
      assert_equal 14, body["printer_model_id"].as_i
      assert_json_null(body, "image_url")
    end
  end

  def test_create_defaults_blank_model_numeric_fields_to_zero
    with_server do |server|
      server.printer_model_records.clear
      server.printer_model_records << JSON.parse({
        "id"                      => 15,
        "name"                    => "Blank Numbers",
        "x_size"                  => "",
        "y_size"                  => "",
        "z_size"                  => "",
        "printer_manufacturer_id" => "",
        "filament_size_id"        => "",
      }.to_json)

      code, _output, error = run_cli(["printers", "create", "--model=15"], api_env(server))

      assert_equal 0, code
      assert_empty error
      post = server.calls.find { |call| call.method == "POST" && call.path == "/api/user_printers" }.not_nil!
      body = JSON.parse(post.body.not_nil!)
      assert_printer_payload_keys(body)
      assert_equal 15, body["printer_model_id"].as_i
      assert_equal "Blank Numbers", body["name"].as_s
      assert_equal "FDM", body["printer_type"].as_s
      assert_equal 0, body["x_size"].as_i
      assert_equal 0, body["y_size"].as_i
      assert_equal 0, body["z_size"].as_i
      assert_equal 0, body["printer_manufacturer_id"].as_i
      assert_equal 0, body["filament_size_id"].as_i
      assert_json_null(body, "custom_name")
      assert_json_null(body, "image_url")
    end
  end

  def test_create_maps_numeric_model_printer_types_to_names
    {0 => "FDM", 1 => "SLA"}.each do |type, expected|
      with_server do |server|
        server.printer_model_records.clear
        server.printer_model_records << JSON.parse({
          "id"                      => 16,
          "name"                    => "Typed Model",
          "printer_type"            => type,
          "x_size"                  => 100,
          "y_size"                  => 200,
          "z_size"                  => 300,
          "printer_manufacturer_id" => 1,
          "filament_size_id"        => 2,
        }.to_json)

        code, _output, error = run_cli(["printers", "create", "--model=16"], api_env(server))

        assert_equal 0, code, type.to_s
        assert_empty error, type.to_s
        post = server.calls.find { |call| call.method == "POST" && call.path == "/api/user_printers" }.not_nil!
        body = JSON.parse(post.body.not_nil!)
        assert_printer_payload_keys(body)
        assert_equal 16, body["printer_model_id"].as_i, type.to_s
        assert_equal expected, body["printer_type"].as_s, type.to_s
      end
    end
  end

  def test_create_rejects_an_unknown_model_printer_type_before_the_create_post
    with_server do |server|
      server.printer_model_records.clear
      server.printer_model_records << JSON.parse({
        "id"           => 18,
        "name"         => "Resin Model",
        "printer_type" => "resin",
      }.to_json)

      code, output, error = run_cli(["printers", "create", "--model=18"], api_env(server))

      assert_equal 1, code
      assert_empty output
      assert_includes error, %(the printer model has an unknown printer type "resin")
      refute server.calls.any? { |call| call.method == "POST" && call.path == "/api/user_printers" }
    end
  end

  def test_create_treats_a_model_name_starting_with_a_digit_as_a_name
    with_server do |server|
      server.printer_model_records << JSON.parse(%({"id": 12, "name": "3D-Printer"}))

      code, _output, error = run_cli(create_args_without("name") + ["--model=3D-Printer"], api_env(server))

      assert_equal 0, code
      assert_empty error
      body = JSON.parse(server.calls.last.body.not_nil!)
      assert_equal 12, body["printer_model_id"].as_i
    end
  end

  def test_create_finds_a_model_on_a_later_catalog_page
    with_server do |server|
      server.printer_model_records.clear
      (1..100).each do |i|
        server.printer_model_records << JSON.parse({"id" => i, "name" => "Model #{i}"}.to_json)
      end
      server.printer_model_records << JSON.parse({
        "id"                      => 101,
        "name"                    => "Target Model",
        "x_size"                  => 250,
        "y_size"                  => 210,
        "z_size"                  => 220,
        "printer_type"            => "FDM",
        "printer_manufacturer_id" => 1,
        "printer_manufacturer"    => {"id" => 1, "name" => "Prusa"},
      }.to_json)

      code, _output, error = run_cli(["printers", "create", "--model=Target Model"], api_env(server))

      assert_equal 0, code
      assert_empty error
      post = server.calls.find { |call| call.method == "POST" && call.path == Drar::Client::USER_PRINTERS_PATH }.not_nil!
      body = JSON.parse(post.body.not_nil!)
      assert_equal 101, body["printer_model_id"].as_i

      catalog_calls = server.calls.select { |call| call.method == "GET" && call.path == Drar::Client::PRINTER_MODELS_PATH }
      assert catalog_calls.size >= 2, "the catalog was not followed across pages"
      assert_includes catalog_calls.last.query.to_s, "since=100"
    end
  end

  def test_create_finds_a_model_on_the_third_catalog_page_by_name
    with_server do |server|
      add_target_model_on_the_third_catalog_page(server)

      code, _output, error = run_cli(["printers", "create", "--model=Target Model"], api_env(server))

      assert_equal 0, code
      assert_empty error
      post = server.calls.find { |call| call.method == "POST" && call.path == "/api/user_printers" }.not_nil!
      body = JSON.parse(post.body.not_nil!)
      assert_printer_payload_keys(body)
      assert_equal 251, body["printer_model_id"].as_i
      assert_equal "Target Model", body["name"].as_s
      assert_equal "SLA", body["printer_type"].as_s
      assert_equal 310, body["x_size"].as_i
      assert_equal 220, body["y_size"].as_i
      assert_equal 330, body["z_size"].as_i
      assert_equal 2, body["printer_manufacturer_id"].as_i
      assert_equal 3, body["filament_size_id"].as_i
      assert_equal "https://example.test/target-model.png", body["image_url"].as_s
      assert_json_null(body, "custom_name")

      catalog_calls = server.calls.select { |call| call.method == "GET" && call.path == "/api/printers/models" }
      assert_equal 3, catalog_calls.size
      assert_equal(
        ["limit=100", "limit=100&since=100", "limit=100&since=200"],
        catalog_calls.map(&.query.to_s),
      )
    end
  end

  def test_create_finds_a_model_on_the_third_catalog_page_by_id
    with_server do |server|
      add_target_model_on_the_third_catalog_page(server)

      code, _output, error = run_cli(["printers", "create", "--model=251"], api_env(server))

      assert_equal 0, code
      assert_empty error
      post = server.calls.find { |call| call.method == "POST" && call.path == "/api/user_printers" }.not_nil!
      body = JSON.parse(post.body.not_nil!)
      assert_printer_payload_keys(body)
      assert_equal 251, body["printer_model_id"].as_i
      assert_equal "Target Model", body["name"].as_s
      assert_equal "SLA", body["printer_type"].as_s
      assert_equal 310, body["x_size"].as_i
      assert_equal 220, body["y_size"].as_i
      assert_equal 330, body["z_size"].as_i
      assert_equal 2, body["printer_manufacturer_id"].as_i
      assert_equal 3, body["filament_size_id"].as_i
      assert_equal "https://example.test/target-model.png", body["image_url"].as_s
      assert_json_null(body, "custom_name")

      catalog_calls = server.calls.select { |call| call.method == "GET" && call.path == "/api/printers/models" }
      assert_equal 3, catalog_calls.size
      assert_equal(
        ["limit=100", "limit=100&since=100", "limit=100&since=200"],
        catalog_calls.map(&.query.to_s),
      )
    end
  end

  def test_create_detects_an_ambiguous_model_name_on_the_third_catalog_page
    with_server do |server|
      server.printer_model_records.clear
      (1..200).each do |i|
        server.printer_model_records << JSON.parse({"id" => i, "name" => "Model #{i}", "printer_type" => "FDM"}.to_json)
      end
      [201, 202].each do |id|
        server.printer_model_records << JSON.parse({
          "id"           => id,
          "name"         => "Target Model",
          "printer_type" => "FDM",
        }.to_json)
      end

      code, output, error = run_cli(["printers", "create", "--model=Target Model"], api_env(server))

      assert_equal 2, code
      assert_empty output
      assert_includes error, %(--model "Target Model" matches several printer models; pass the id)
      refute server.calls.any? { |call| call.method == "POST" && call.path == "/api/user_printers" }
    end
  end

  def test_create_validates_other_flags_before_resolving_a_model
    [
      {["--model=10", "--x-size=abc"], "--x-size needs a positive number"},
      {["--model=10", "--type=bogus"], "--type must be one of FDM, SLA, or the type id 0 or 1"},
      {["--model=10", "--manufacturer=0"], "--manufacturer needs a positive number"},
    ].each do |flags, message|
      assert_create_usage(["printers", "create"] + flags, message)
    end
  end

  def test_create_validates_every_flag_before_reading_the_model_catalog
    [
      {"--name=", "--name needs a value"},
      {"--x-size=0", "--x-size needs a positive number"},
      {"--y-size=-1", "--y-size needs a positive number"},
      {"--z-size=abc", "--z-size needs a positive number"},
      {"--type=resin", "--type must be one of FDM, SLA, or the type id 0 or 1"},
      {"--manufacturer=0", "--manufacturer needs a positive number"},
      {"--filament-size=-1", "--filament-size needs a positive number"},
      {"--image-url=", "--image-url needs a value"},
    ].each do |flag, message|
      assert_create_usage(["printers", "create", "--model=10", flag], message)
    end
  end

  def test_create_overrides_each_model_field_with_its_flag
    [
      {"--name=Override Name", "custom_name", %("Override Name")},
      {"--x-size=101", "x_size", "101"},
      {"--y-size=202", "y_size", "202"},
      {"--z-size=303", "z_size", "303"},
      {"--type=sla", "printer_type", %("SLA")},
      {"--manufacturer=7", "printer_manufacturer_id", "7"},
      {"--filament-size=8", "filament_size_id", "8"},
      {"--image-url=https://example.test/override.png", "image_url", %("https://example.test/override.png")},
    ].each do |flag, field, expected|
      with_server do |server|
        server.printer_model_records.clear
        server.printer_model_records << JSON.parse({
          "id"                      => 30,
          "name"                    => "Catalog Model",
          "printer_type"            => "FDM",
          "x_size"                  => 100,
          "y_size"                  => 200,
          "z_size"                  => 300,
          "printer_manufacturer_id" => 2,
          "printer_manufacturer"    => {"id" => 2, "name" => "Catalog Maker"},
          "filament_size_id"        => 4,
          "filament_size"           => {"id" => 4, "name" => "2.85"},
          "image_url"               => "https://example.test/catalog-model.png",
        }.to_json)

        code, _output, error = run_cli(
          ["printers", "create", "--model=30", flag],
          api_env(server),
        )

        assert_equal 0, code, flag
        assert_empty error, flag
        body = JSON.parse(server.calls.last.body.not_nil!)
        assert_printer_payload_keys(body)
        expected_fields = {
          "custom_name"             => "null",
          "name"                    => %("Catalog Model"),
          "printer_type"            => %("FDM"),
          "x_size"                  => "100",
          "y_size"                  => "200",
          "z_size"                  => "300",
          "printer_manufacturer_id" => "2",
          "printer_model_id"        => "30",
          "filament_size_id"        => "4",
          "image_url"               => %("https://example.test/catalog-model.png"),
        }
        expected_fields[field] = expected
        expected_fields.each do |key, value|
          assert_equal value, body[key].to_json, "#{flag}: #{key}"
        end
      end
    end
  end

  def test_create_keeps_explicit_overrides_alongside_a_model
    with_server do |server|
      args = [
        "printers", "create", "--model=10",
        "--name=Workshop",
        "--x-size=250",
        "--y-size=210",
        "--z-size=220",
        "--type=sla",
        "--manufacturer=1",
        "--filament-size=3",
        "--image-url=https://example.test/prusa-mk4.png",
      ]
      code, _output, error = run_cli(args, api_env(server))

      assert_equal 0, code
      assert_empty error
      body = JSON.parse(server.calls.last.body.not_nil!)
      assert_equal 10, body["printer_model_id"].as_i
      assert_equal "MK4", body["name"].as_s
      assert_equal 250, body["x_size"].as_i
      assert_equal 210, body["y_size"].as_i
      assert_equal 220, body["z_size"].as_i
      assert_equal "SLA", body["printer_type"].as_s
      assert_equal 1, body["printer_manufacturer_id"].as_i
      assert_equal "Workshop", body["custom_name"].as_s
      assert_equal 3, body["filament_size_id"].as_i
      assert_equal "https://example.test/prusa-mk4.png", body["image_url"].as_s
    end
  end

  def test_create_rejects_an_unknown_model_before_the_create_post
    [
      {"99", %(--model has no printer model "99")},
      {"Nope", %(--model has no printer model "Nope")},
    ].each do |value, message|
      with_server do |server|
        code, output, error = run_cli(["printers", "create", "--model=#{value}"], api_env(server))

        assert_equal 2, code
        assert_empty output
        assert_includes error, message
        refute server.calls.any? { |call| call.method == "POST" && call.path == Drar::Client::USER_PRINTERS_PATH }
      end
    end
  end

  def test_create_requires_an_exact_model_name
    with_server do |server|
      code, output, error = run_cli(["printers", "create", "--model=MK"], api_env(server))

      assert_equal 2, code
      assert_empty output
      assert_includes error, %(--model has no printer model "MK")
      refute server.calls.any? { |call| call.method == "POST" && call.path == "/api/user_printers" }
    end
  end

  def test_create_rejects_an_ambiguous_model_name_before_the_create_post
    with_server do |server|
      server.printer_model_records << JSON.parse(%({"id": 11, "name": "MK4"}))

      code, output, error = run_cli(["printers", "create", "--model=MK4"], api_env(server))

      assert_equal 2, code
      assert_empty output
      assert_includes error, %(--model "MK4" matches several printer models; pass the id)
      refute server.calls.any? { |call| call.method == "POST" && call.path == Drar::Client::USER_PRINTERS_PATH }
    end
  end

  def test_create_rejects_empty_flag_values_before_the_api_call
    REQUIRED_CREATE_FLAGS.each do |flag, _value|
      assert_create_usage(create_args({flag => ""}), "--#{flag} needs a value")
    end

    ["filament-size", "image-url"].each do |flag|
      assert_create_usage(create_args({flag => ""}), "--#{flag} needs a value")
    end
  end

  def test_create_rejects_empty_or_invalid_model_values_before_the_api_call
    assert_create_usage(create_args({"model" => ""}), "--model needs a value")

    ["0", "-1", "1.5", "9223372036854775808"].each do |value|
      assert_create_usage(create_args({"model" => value}), "--model needs a positive number")
    end
  end

  def test_create_refuses_the_old_printer_model_id_flag
    assert_create_usage(["printers", "create", "--printer-model-id=10"], "--printer-model-id")
  end

  def test_create_refuses_the_removed_custom_name_flag
    with_server do |server|
      code, output, error = run_cli(
        ["printers", "create", "--model=10", "--custom-name=Workshop"],
        api_env(server),
      )

      assert_equal 2, code
      assert_empty output
      assert_includes error, "--custom-name"
      assert_empty server.calls
    end
  end

  def test_create_rejects_non_positive_or_overflow_sizes_before_the_api_call
    ["x-size", "y-size", "z-size"].each do |flag|
      ["0", "-1", "abc", "1.5", "2147483648"].each do |value|
        assert_create_usage(create_args({flag => value}), "--#{flag} needs a positive number")
      end
    end
  end

  def test_create_rejects_non_positive_or_overflow_filament_size_ids_before_the_api_call
    ["0", "-1", "9223372036854775808"].each do |value|
      assert_create_usage(create_args({"filament-size" => value}), "--filament-size needs a positive number")
    end
  end

  def test_create_resolves_a_filament_size_name_to_its_id
    with_server do |server|
      code, _output, error = run_cli(create_args({"filament-size" => "1.75"}), api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal [Drar::Client::USER_PRINTERS_PATH], server.calls.map(&.path)
      body = JSON.parse(server.calls.last.body.not_nil!)
      assert_equal 3, body["filament_size_id"].as_i
    end
  end

  def test_create_matches_a_filament_size_name_ignoring_case
    with_server do |server|
      code, _output, error = run_cli(create_args({"filament-size" => "N/A"}), api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal [Drar::Client::USER_PRINTERS_PATH], server.calls.map(&.path)
      body = JSON.parse(server.calls.last.body.not_nil!)
      assert_equal 4, body["filament_size_id"].as_i
    end
  end

  def test_create_uses_a_numeric_filament_size_id_without_reading_the_dictionary
    with_server do |server|
      code, _output, error = run_cli(create_args({"filament-size" => "5"}), api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal [Drar::Client::USER_PRINTERS_PATH], server.calls.map(&.path)
      body = JSON.parse(server.calls.last.body.not_nil!)
      assert_equal 5, body["filament_size_id"].as_i
    end
  end

  def test_create_treats_a_numeric_filament_size_as_an_id_not_a_size_name
    with_server do |server|
      # The dictionary has id 2 => "3" and id 3 => "1.75": the number 3 is the
      # id of "1.75", not the id whose size is named "3".
      code, _output, error = run_cli(create_args({"filament-size" => "3"}), api_env(server))

      assert_equal 0, code
      assert_empty error
      body = JSON.parse(server.calls.last.body.not_nil!)
      assert_equal 3, body["filament_size_id"].as_i
    end
  end

  def test_create_rejects_a_filament_size_name_not_in_the_builtin_sizes
    with_server do |server|
      code, output, error = run_cli(create_args({"filament-size" => "9.99"}), api_env(server))

      assert_equal 2, code
      assert_empty output
      assert_includes error, %(--filament-size has no filament size "9.99")
      assert_empty server.calls
    end
  end

  def test_create_refuses_the_old_filament_size_id_flag
    with_server do |server|
      code, output, error = run_cli(
        ["printers", "create", "--model=10", "--filament-size-id=3"],
        api_env(server),
      )

      assert_equal 2, code
      assert_empty output
      assert_includes error, "--filament-size-id"
      assert_empty server.calls
    end
  end

  def test_create_rejects_non_positive_or_overflow_manufacturer_ids_before_the_api_call
    ["0", "-1", "9223372036854775808"].each do |value|
      assert_create_usage(create_args({"manufacturer" => value}), "--manufacturer needs a positive number")
    end
  end

  def test_create_accepts_type_names_and_ids_and_normalizes_them
    {
      "FDM" => "FDM",
      "fdm" => "FDM",
      "Fdm" => "FDM",
      "SLA" => "SLA",
      "sla" => "SLA",
      "Sla" => "SLA",
      "0"   => "FDM",
      "1"   => "SLA",
    }.each do |value, expected|
      with_server do |server|
        code, _output, error = run_cli(create_args({"type" => value}), api_env(server))

        assert_equal 0, code, value
        assert_empty error, value
        body = JSON.parse(server.calls.last.body.not_nil!)
        assert_equal expected, body["printer_type"].as_s, value
      end
    end
  end

  def test_create_rejects_an_unknown_type_before_the_api_call
    ["resin", "bogus", "2", "-1", "1.5"].each do |value|
      assert_create_usage(create_args({"type" => value}), "--type must be one of FDM, SLA")
    end
  end

  def test_create_resolves_a_manufacturer_name_case_insensitively
    {
      "Prusa"  => 1,
      "prusa"  => 1,
      "PRUSA"  => 1,
      "Elegoo" => 2,
    }.each do |name, id|
      with_server do |server|
        code, _output, error = run_cli(create_args({"manufacturer" => name}), api_env(server))

        assert_equal 0, code, name
        assert_empty error, name
        assert_equal [
          Drar::Client::PRINTER_MANUFACTURERS_PATH,
          Drar::Client::USER_PRINTERS_PATH,
        ], server.calls.map(&.path), name
        body = JSON.parse(server.calls.last.body.not_nil!)
        assert_equal id, body["printer_manufacturer_id"].as_i, name
      end
    end
  end

  def test_create_rejects_an_ambiguous_manufacturer_name
    with_server do |server|
      server.printer_manufacturer_records << JSON.parse(%({"id": 3, "name": "Prusa"}))

      code, output, error = run_cli(create_args({"manufacturer" => "Prusa"}), api_env(server))

      assert_equal 2, code
      assert_empty output
      assert_includes error, %(--manufacturer "Prusa" matches several printer manufacturers; pass the id)
      refute server.calls.any? { |call| call.method == "POST" && call.path == Drar::Client::USER_PRINTERS_PATH }
    end
  end

  def test_create_uses_a_numeric_manufacturer_id_without_reading_the_catalog
    with_server do |server|
      code, _output, error = run_cli(create_args({"manufacturer" => "2"}), api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal [Drar::Client::USER_PRINTERS_PATH], server.calls.map(&.path)
      body = JSON.parse(server.calls.last.body.not_nil!)
      assert_equal 2, body["printer_manufacturer_id"].as_i
    end
  end

  def test_create_rejects_a_manufacturer_name_not_in_the_catalog
    ["Nope", "abc", "1.5"].each do |name|
      with_server do |server|
        code, output, error = run_cli(create_args({"manufacturer" => name}), api_env(server))

        assert_equal 2, code, name
        assert_empty output, name
        assert_includes error, %(--manufacturer has no printer manufacturer "#{name}"), name
        assert_equal [Drar::Client::PRINTER_MANUFACTURERS_PATH], server.calls.map(&.path), name
      end
    end
  end

  def test_create_validates_type_and_manufacturer_before_reading_the_catalog
    [
      {"--type=bogus", "--type must be one of FDM, SLA, or the type id 0 or 1"},
      {"--manufacturer=0", "--manufacturer needs a positive number"},
    ].each do |flag, message|
      with_server do |server|
        code, output, error = run_cli(["printers", "create", "--model=10", flag], api_env(server))

        assert_equal 2, code, flag
        assert_empty output, flag
        assert_includes error, message, flag
        assert_empty server.calls, flag
      end
    end
  end

  def test_create_sends_every_optional_flag_with_json_types
    with_server do |server|
      args = create_args({
        "name"          => "Workshop",
        "x-size"        => "250",
        "y-size"        => "210",
        "z-size"        => "220",
        "type"          => "SLA",
        "manufacturer"  => "1",
        "model"         => "10",
        "filament-size" => "3",
        "image-url"     => "https://example.test/prusa-mk4.png",
      })
      code, output, error = run_cli(args, api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_match /id\s+10/, output

      call = server.calls.last
      assert_equal "POST", call.method
      assert_equal Drar::Client::USER_PRINTERS_PATH, call.path

      body = JSON.parse(call.body.not_nil!)
      assert_equal %w[
        custom_name filament_size_id image_url name printer_manufacturer_id
        printer_model_id printer_type x_size y_size z_size
      ], body.as_h.keys.sort!
      assert_equal "MK4", body["name"].as_s
      assert_equal "Workshop", body["custom_name"].as_s
      assert_equal "SLA", body["printer_type"].as_s
      assert_equal "https://example.test/prusa-mk4.png", body["image_url"].as_s
      assert_equal 250, body["x_size"].as_i
      assert_equal 210, body["y_size"].as_i
      assert_equal 220, body["z_size"].as_i
      assert_equal 1, body["printer_manufacturer_id"].as_i
      assert_equal 10, body["printer_model_id"].as_i
      assert_equal 3, body["filament_size_id"].as_i
    end
  end

  def test_create_omits_optional_fields_that_were_not_passed
    with_server do |server|
      code, _output, error = run_cli(create_args, api_env(server))

      assert_equal 0, code
      assert_empty error
      body = JSON.parse(server.calls.last.body.not_nil!)

      assert_equal %w[
        custom_name name printer_manufacturer_id printer_type x_size y_size z_size
      ], body.as_h.keys.sort!
      ["image_url", "printer_model_id", "filament_size_id"].each do |field|
        refute body.as_h.has_key?(field)
      end
    end
  end

  def test_create_succeeds_without_a_name_when_a_model_is_given
    with_server do |server|
      args = create_args_without("name") + ["--model=10"]
      code, output, error = run_cli(args, api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_match /id\s+10/, output

      call = server.calls.last
      assert_equal "POST", call.method
      assert_equal "/api/user_printers", call.path

      body = JSON.parse(call.body.not_nil!)
      assert_printer_payload_keys(body)
      assert_equal 10, body["printer_model_id"].as_i
      assert_equal "MK4", body["name"].as_s
      assert_equal "FDM", body["printer_type"].as_s
      assert_equal 250, body["x_size"].as_i
      assert_equal 210, body["y_size"].as_i
      assert_equal 220, body["z_size"].as_i
      assert_equal 1, body["printer_manufacturer_id"].as_i
      assert_equal 1, body["filament_size_id"].as_i
      assert_json_null(body, "custom_name")
      assert_json_null(body, "image_url")
    end
  end

  def test_create_sets_name_and_custom_name_from_name_without_a_model
    with_server do |server|
      code, _output, error = run_cli(create_args({"name" => "Workshop"}), api_env(server))

      assert_equal 0, code
      assert_empty error
      body = JSON.parse(server.calls.last.body.not_nil!)
      assert_equal "Workshop", body["name"].as_s
      assert_equal "Workshop", body["custom_name"].as_s
    end
  end

  def test_create_with_a_model_keeps_the_model_name_and_sets_custom_name_from_name
    with_server do |server|
      code, _output, error = run_cli(
        ["printers", "create", "--model=10", "--name=Workshop"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      body = JSON.parse(server.calls.last.body.not_nil!)
      assert_equal "MK4", body["name"].as_s
      assert_equal "Workshop", body["custom_name"].as_s
    end
  end

  def test_create_reports_a_422_validation_error_from_the_api
    with_server do |server|
      long_name = "a" * 256
      code, output, error = run_cli(create_args({"name" => long_name}), api_env(server))

      assert_equal 1, code
      assert_empty output
      assert_equal(
        "drarctl: printers create: the server rejected these values\n" \
        "* --name=#{long_name}: is too long (maximum is 255 characters)\n" \
        "* --name=#{long_name} (custom_name): is too long (maximum is 255 characters)\n",
        error,
      )
      refute_includes error, %({"success":false})
      refute_includes error, %("code":"too_long")
      assert_equal 1, server.calls.size

      call = server.calls.last
      assert_equal "POST", call.method
      assert_equal "/api/user_printers", call.path
      body = JSON.parse(call.body.not_nil!)
      assert_equal 256, body["name"].as_s.size
      assert_equal 256, body["custom_name"].as_s.size
    end
  end

  def test_create_reports_every_validation_field_from_the_api
    with_server do |server|
      long_name = "a" * 256
      long_custom_name = "b" * 256
      server.printer_model_records.clear
      server.printer_model_records << JSON.parse({
        "id"                      => 30,
        "name"                    => long_name,
        "printer_type"            => "FDM",
        "x_size"                  => 250,
        "y_size"                  => 210,
        "z_size"                  => 220,
        "printer_manufacturer_id" => 1,
        "filament_size_id"        => 1,
      }.to_json)
      args = ["printers", "create", "--model=30", "--name=#{long_custom_name}"]
      code, output, error = run_cli(args, api_env(server))

      assert_equal 1, code
      assert_empty output
      assert_equal(
        "drarctl: printers create: the server rejected these values\n" \
        "* --name=#{long_custom_name}: is too long (maximum is 255 characters)\n" \
        "* --name=#{long_custom_name} (custom_name): is too long (maximum is 255 characters)\n",
        error,
      )
      assert_equal 2, server.calls.size

      call = server.calls.last
      assert_equal "POST", call.method
      assert_equal "/api/user_printers", call.path
      body = JSON.parse(call.body.not_nil!)
      assert_equal 256, body["name"].as_s.size
      assert_equal 256, body["custom_name"].as_s.size
    end
  end

  def test_verbose_create_validation_error_traces_the_raw_response_body
    with_server do |server|
      long_name = "a" * 256
      code, output, error = run_cli(create_args({"name" => long_name}) + ["--verbose"], api_env(server))

      assert_equal 1, code
      assert_empty output
      assert_includes(
        error,
        "drarctl: printers create: the server rejected these values\n" \
        "* --name=#{long_name} (name): is too long (maximum is 255 characters)\n" \
        "* --name=#{long_name} (custom_name): is too long (maximum is 255 characters)\n",
      )
      assert_includes(
        error,
        %({"success":false,"error":{"fields":{"name":[{"code":"too_long","message":"is too long (maximum is 255 characters)"}],"custom_name":[{"code":"too_long","message":"is too long (maximum is 255 characters)"}]}}}),
      )
      assert_equal 1, server.calls.size

      call = server.calls.last
      assert_equal "POST", call.method
      assert_equal "/api/user_printers", call.path
      body = JSON.parse(call.body.not_nil!)
      assert_equal 256, body["name"].as_s.size
      assert_equal 256, body["custom_name"].as_s.size
    end
  end

  def test_update_validation_error_uses_the_update_action_in_the_headline
    body = <<-JSON
      {"success":false,"error":{"fields":{"status":[{"code":"invalid","message":"is not included in the list"}]}}}
      JSON
    with_json_stub(body, HTTP::Status::UNPROCESSABLE_ENTITY) do |url|
      env = {"DRAR_API_URL" => url, "DRAR_ACCESS_TOKEN" => "some-token"}
      code, output, error = run_cli(["printers", "update", "7", "--status=working"], env)

      assert_equal 1, code
      assert_empty output
      assert_equal(
        "drarctl: printers update: the server rejected these values\n" \
        "* --status=working: is not included in the list\n",
        error,
      )
    end
  end

  def test_create_maps_api_fields_to_the_flags_and_shows_the_values_that_were_passed
    body = <<-JSON
      {"success":false,"error":{"fields":{"x_size":[{"code":"invalid","message":"is not a number"}],"printer_manufacturer_id":["is missing"],"name":["is missing"],"custom_name":["is missing"],"printer_type":["is missing"],"printer_model_id":["is missing"]}}}
      JSON
    args = [
      "printers", "create",
      "--name=Workshop",
      "--x-size=100", "--x-size=250",
      "--y-size=210", "--z-size=220",
      "--type=FDM", "--manufacturer=3",
    ]
    with_json_stub(body, HTTP::Status::UNPROCESSABLE_ENTITY) do |url|
      env = {"DRAR_API_URL" => url, "DRAR_ACCESS_TOKEN" => "some-token"}
      code, output, error = run_cli(args, env)

      assert_equal 1, code
      assert_empty output
      assert_equal(
        "drarctl: printers create: the server rejected these values\n" \
        "* --x-size=250: is not a number\n" \
        "* --manufacturer=3 (printer_manufacturer_id): is missing\n" \
        "* --name=Workshop: is missing\n" \
        "* --name=Workshop (custom_name): is missing\n" \
        "* --type=FDM (printer_type): is missing\n" \
        "* --model (printer_model_id): is missing\n",
        error,
      )
    end
  end

  def test_update_maps_api_fields_to_update_flags_not_create_flags
    body = <<-JSON
      {"success":false,"error":{"fields":{"status":["is not included in the list"],"custom_name":["is missing"],"printer_type":["is missing"],"printer_manufacturer_id":["is missing"],"x_size":["is missing"]}}}
      JSON
    args = ["printers", "update", "7", "--status=working"]
    with_json_stub(body, HTTP::Status::UNPROCESSABLE_ENTITY) do |url|
      env = {"DRAR_API_URL" => url, "DRAR_ACCESS_TOKEN" => "some-token"}
      code, output, error = run_cli(args, env)

      assert_equal 1, code
      assert_empty output
      assert_equal(
        "drarctl: printers update: the server rejected these values\n" \
        "* --status=working: is not included in the list\n" \
        "* custom_name: is missing\n" \
        "* printer_type: is missing\n" \
        "* printer_manufacturer_id: is missing\n" \
        "* x_size: is missing\n",
        error,
      )
    end
  end

  def test_an_api_field_without_a_flag_mapping_keeps_its_raw_name
    body = %({"success":false,"error":{"fields":{"x_size":["is not a number"],"mystery_field":["is missing"]}}})
    with_json_stub(body, HTTP::Status::UNPROCESSABLE_ENTITY) do |url|
      env = {"DRAR_API_URL" => url, "DRAR_ACCESS_TOKEN" => "some-token"}
      code, output, error = run_cli(["printers", "update", "7", "--status=working"], env)

      assert_equal 1, code
      assert_empty output
      assert_equal(
        "drarctl: printers update: the server rejected these values\n" \
        "* x_size: is not a number\n" \
        "* mystery_field: is missing\n",
        error,
      )
    end
  end

  def test_verbose_shows_the_api_field_even_when_the_flag_name_matches
    body = %({"success":false,"error":{"fields":{"status":["is not included in the list"]}}})
    with_json_stub(body, HTTP::Status::UNPROCESSABLE_ENTITY) do |url|
      env = {"DRAR_API_URL" => url, "DRAR_ACCESS_TOKEN" => "some-token"}
      code, output, error = run_cli(["printers", "update", "7", "--status=working", "--verbose"], env)

      assert_equal 1, code
      assert_empty output
      assert_includes error, "* --status=working (status): is not included in the list\n"
      refute_includes error, "(status) (status)"
    end
  end

  def test_a_non_field_api_error_shows_only_the_api_message
    with_json_stub(%({"error":"unknown record"}), HTTP::Status::UNPROCESSABLE_ENTITY) do |url|
      env = {"DRAR_API_URL" => url, "DRAR_ACCESS_TOKEN" => "some-token"}
      code, output, error = run_cli(["printers", "list"], env)

      assert_equal 1, code
      assert_empty output
      assert_equal "drarctl: unknown record\n", error
      refute_includes error, "the server rejected these values"
      refute_includes error, "* "
    end
  end

  def test_an_empty_422_response_falls_back_to_the_refused_request_message
    with_json_stub("", HTTP::Status::UNPROCESSABLE_ENTITY) do |url|
      env = {"DRAR_API_URL" => url, "DRAR_ACCESS_TOKEN" => "some-token"}
      code, output, error = run_cli(["printers", "list"], env)

      assert_equal 1, code
      assert_empty output
      assert_equal "drarctl: the API refused the request\n", error
    end
  end

  def test_a_malformed_422_response_falls_back_to_the_refused_request_message
    with_json_stub("not json", HTTP::Status::UNPROCESSABLE_ENTITY) do |url|
      env = {"DRAR_API_URL" => url, "DRAR_ACCESS_TOKEN" => "some-token"}
      code, output, error = run_cli(["printers", "list"], env)

      assert_equal 1, code
      assert_empty output
      assert_equal "drarctl: the API refused the request\n", error
    end
  end

  def test_a_422_response_without_usable_fields_falls_back_to_the_refused_request_message
    [
      %({"success":false}),
      %({"success":false,"error":{"fields":{}}}),
      %({"success":false,"error":{"fields":[]}}),
      %({"success":false,"error":{"fields":{"name":"not an array"}}}),
    ].each do |body|
      with_json_stub(body, HTTP::Status::UNPROCESSABLE_ENTITY) do |url|
        env = {"DRAR_API_URL" => url, "DRAR_ACCESS_TOKEN" => "some-token"}
        code, output, error = run_cli(["printers", "list"], env)

        assert_equal 1, code, body
        assert_empty output, body
        assert_equal "drarctl: the API refused the request\n", error, body
      end
    end
  end

  def test_a_404_response_without_an_explanation_falls_back_to_the_refused_request_message
    with_json_stub("", HTTP::Status::NOT_FOUND) do |url|
      env = {"DRAR_API_URL" => url, "DRAR_ACCESS_TOKEN" => "some-token"}
      code, output, error = run_cli(["printers", "list"], env)

      assert_equal 1, code
      assert_empty output
      assert_equal "drarctl: the API refused the request\n", error
    end
  end

  def test_a_500_response_without_an_explanation_falls_back_to_the_server_failure_message
    with_json_stub("", HTTP::Status::INTERNAL_SERVER_ERROR) do |url|
      env = {"DRAR_API_URL" => url, "DRAR_ACCESS_TOKEN" => "some-token"}
      code, output, error = run_cli(["printers", "list"], env)

      assert_equal 1, code
      assert_empty output
      assert_equal "drarctl: the API failed to serve the request\n", error
    end
  end

  def test_a_401_response_without_an_explanation_remains_refused_credentials
    with_json_stub("", HTTP::Status::UNAUTHORIZED) do |url|
      env = {"DRAR_API_URL" => url, "DRAR_ACCESS_TOKEN" => "some-token"}
      code, output, error = run_cli(["printers", "list"], env)

      assert_equal 4, code
      assert_empty output
      assert_includes error, "refused the credentials"
      assert_includes error, url
      assert_includes error, "drarctl auth login"
      refute_includes error, "the server rejected these values"
    end
  end

  def test_client_create_printer_sends_explicit_nil_fields_as_json_null
    Drar::Fake::Server.run do |server|
      server.client.create_printer({
        "name"                    => "Prusa MK4",
        "custom_name"             => nil,
        "x_size"                  => "250",
        "y_size"                  => 210,
        "z_size"                  => 220,
        "printer_type"            => "FDM",
        "printer_manufacturer_id" => "1",
        "printer_model_id"        => nil,
        "filament_size_id"        => nil,
        "image_url"               => nil,
      })

      call = server.calls.last
      assert_equal "POST", call.method
      assert_equal "/api/user_printers", call.path
      body = JSON.parse(call.body.not_nil!)
      assert_equal %w[
        custom_name filament_size_id image_url name printer_manufacturer_id
        printer_model_id printer_type x_size y_size z_size
      ], body.as_h.keys.sort!
      ["custom_name", "printer_model_id", "filament_size_id", "image_url"].each do |field|
        assert body.as_h.has_key?(field), "#{field} is missing from the payload"
        assert_nil body[field].raw, "#{field} should be null"
      end
      assert_equal "Prusa MK4", body["name"].as_s
      assert_equal "FDM", body["printer_type"].as_s
      assert_equal 250, body["x_size"].as_i
      assert_equal 210, body["y_size"].as_i
      assert_equal 220, body["z_size"].as_i
      assert_equal 1, body["printer_manufacturer_id"].as_i
    end
  end

  def test_client_update_printer_still_omits_nil_fields
    Drar::Fake::Server.run do |server|
      server.client.update_printer(7, {"name" => nil, "custom_name" => "Bar"})

      call = server.calls.last
      assert_equal "PUT", call.method
      assert_equal "/api/user_printers/7", call.path
      body = JSON.parse(call.body.not_nil!)
      assert_equal "Bar", body["custom_name"].as_s
      refute body.as_h.has_key?("name")
    end
  end

  def test_client_create_printer_reports_missing_required_fields_from_the_api
    Drar::Fake::Server.run do |server|
      error = assert_raises(Drar::ClientError) do
        server.client.create_printer({"name" => "Prusa MK4"})
      end

      assert_instance_of Drar::ClientError, error
      assert_equal 422, error.response.try(&.status_code)
      assert_equal(
        "the server rejected these values\n* x_size: This field cannot be null.\n* y_size: This field cannot be null.\n* z_size: This field cannot be null.\n* printer_manufacturer_id: This field cannot be null.",
        error.message.to_s,
      )
      assert_equal "POST", server.calls.last.method
      assert_equal Drar::Client::USER_PRINTERS_PATH, server.calls.last.path
    end
  end

  def test_client_create_printer_prefills_the_fields_of_a_model
    Drar::Fake::Server.run do |server|
      created = server.client.create_printer({
        "printer_model_id" => 10,
        "custom_name"      => "Workshop",
      })

      assert_equal 10, created["id"].as_i
      record = server.printer_records.last
      assert_equal 10, record["printer_model_id"].as_i
      assert_equal "MK4", record["name"].as_s
      assert_equal 250, record["x_size"].as_i
      assert_equal 210, record["y_size"].as_i
      assert_equal 220, record["z_size"].as_i
      assert_equal "FDM", record["printer_type"].as_s
      assert_equal 1, record["printer_manufacturer_id"].as_i
      assert_equal "Workshop", record["custom_name"].as_s
    end
  end

  def test_client_create_printer_keeps_explicit_values_over_a_model
    Drar::Fake::Server.run do |server|
      server.client.create_printer({
        "printer_model_id" => 10,
        "name"             => "Custom",
        "x_size"           => 300,
      })

      record = server.printer_records.last
      assert_equal "Custom", record["name"].as_s
      assert_equal 300, record["x_size"].as_i
      assert_equal 210, record["y_size"].as_i
      assert_equal 220, record["z_size"].as_i
      assert_equal "FDM", record["printer_type"].as_s
      assert_equal 1, record["printer_manufacturer_id"].as_i
    end
  end

  def test_client_create_printer_without_a_name_or_model_reports_name
    Drar::Fake::Server.run do |server|
      error = assert_raises(Drar::ClientError) do
        server.client.create_printer({
          "x_size"                  => 200,
          "y_size"                  => 200,
          "z_size"                  => 200,
          "printer_type"            => "FDM",
          "printer_manufacturer_id" => 1,
        })
      end

      assert_equal 422, error.response.try(&.status_code)
      assert_equal "the server rejected these values\n* name: This field cannot be null.", error.message.to_s
    end
  end

  def test_create_stores_defaults_and_ignores_unknown_fields
    Drar::Fake::Server.run do |server|
      created = server.client.create_printer({
        "name"                    => "Defaulted FDM",
        "x_size"                  => 200,
        "y_size"                  => 200,
        "z_size"                  => 200,
        "printer_manufacturer_id" => 1,
        "unknown_field"           => "ignored",
        "status"                  => "broken",
      })

      assert_equal 10, created["id"].as_i
      record = server.printer_records.last
      assert_equal "working", record["status"].as_s
      assert_equal "FDM", record["printer_type"].as_s
      assert_equal "pending", record["moderation_state"].as_s
      refute record.as_h.has_key?("unknown_field")
    end
  end

  def test_create_normalizes_sla_and_requires_no_moderation_with_a_model
    Drar::Fake::Server.run do |server|
      created = server.client.create_printer({
        "name"                    => "Resin Printer",
        "x_size"                  => 120,
        "y_size"                  => 68,
        "z_size"                  => 150,
        "printer_type"            => "sLa",
        "printer_manufacturer_id" => 1,
        "printer_model_id"        => 10,
      })

      assert_equal 10, created["id"].as_i
      record = server.printer_records.last
      assert_equal "working", record["status"].as_s
      assert_equal "SLA", record["printer_type"].as_s
      assert_equal "not_required", record["moderation_state"].as_s

      page = server.client.printers
      fetched = page.records.find { |entry| entry["id"]?.try(&.as_i?) == 10 }.not_nil!
      assert_equal "working", fetched["status"].as_s
      assert_equal "SLA", fetched["printer_type"].as_s
      assert_equal "not_required", fetched["moderation_state"].as_s
    end
  end

  def test_create_help_documents_required_flags_and_printer_types
    code, output, error = run_cli(["printers", "create", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    ALWAYS_REQUIRED_CREATE_FLAGS.each do |flag, _value|
      line = output.lines.find(&.strip.starts_with?("--#{flag}"))
      assert line, "the help does not list --#{flag}"
      assert_includes line.not_nil!, "--model"
      assert_match /required unless/i, line.not_nil!
      refute_match /\(required\)\s*$/, line.not_nil!
    end

    name_line = output.lines.find(&.strip.starts_with?("--name"))
    assert name_line, "the help does not list --name"
    assert_includes name_line.not_nil!, "--model"
    assert_match /required unless/i, name_line.not_nil!
    refute_match /\(required\)\s*$/, name_line.not_nil!

    model_line = output.lines.find(&.strip.starts_with?("--model"))
    assert model_line, "the help does not list --model"
    assert_includes model_line.not_nil!, "--model=ID|NAME"
    refute output.lines.any?(&.strip.starts_with?("--printer-model-id")),
      "the help still lists --printer-model-id"
    refute output.lines.any?(&.strip.starts_with?("--printer-type")),
      "the help still lists --printer-type"
    refute output.lines.any?(&.strip.starts_with?("--printer-manufacturer-id")),
      "the help still lists --printer-manufacturer-id"
    refute output.lines.any?(&.strip.starts_with?("--custom-name")),
      "the help still lists --custom-name"

    assert_includes output, "FDM"
    assert_includes output, "SLA"

    examples = output.lines.select(&.starts_with?("  $ "))
    refute_empty examples
    examples.each do |example|
      next if example.includes?("--model")
      ALWAYS_REQUIRED_CREATE_FLAGS.each do |flag, _value|
        assert_includes example, "--#{flag}"
      end
    end
    assert examples.any? { |example| example.includes?("--model") && !example.includes?("--name") },
      "no example uses --model without --name"
  end

  def test_create_help_lists_the_filament_sizes
    code, output, error = run_cli(["printers", "create", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    line = output.lines.find(&.strip.starts_with?("--filament-size=ID|NAME"))
    assert line, "the help does not list --filament-size=ID|NAME"
    assert_includes line.not_nil!, "(3, 1.75, n/a, 2.85)"
  end

  def test_update_refuses_every_removed_field_flag
    {
      "--name=Workshop"                                => "drarctl: unknown flag --name=Workshop\n",
      "--x-size=250"                                   => "drarctl: unknown flag --x-size=250\n",
      "--y-size=210"                                   => "drarctl: unknown flag --y-size=210\n",
      "--z-size=220"                                   => "drarctl: unknown flag --z-size=220\n",
      "--type=FDM"                                     => "drarctl: unknown flag --type=FDM\n",
      "--manufacturer=1"                               => "drarctl: unknown flag --manufacturer=1\n",
      "--model=10"                                     => "drarctl: unknown flag --model=10\n",
      "--filament-size=3"                              => "drarctl: unknown flag --filament-size=3\n",
      "--image-url=https://example.test/prusa-mk4.png" => "drarctl: unknown flag --image-url=https://example.test/prusa-mk4.png\n",
      "--custom-name=Workshop"                         => "drarctl: unknown flag --custom-name=Workshop\n",
      "--printer-type=FDM"                             => "drarctl: unknown flag --printer-type=FDM\n",
      "--printer-manufacturer-id=1"                    => "drarctl: unknown flag --printer-manufacturer-id=1\n",
      "--printer-model-id=10"                          => "drarctl: unknown flag --printer-model-id=10\n",
      "--filament-size-id=3"                           => "drarctl: unknown flag --filament-size-id=3\n",
    }.each do |flag, message|
      with_server do |server|
        code, output, error = run_cli(["printers", "update", "7", flag], signed_out_env(server))

        assert_equal 2, code, flag
        assert_empty output, flag
        assert_equal message, error, flag
        assert_empty server.calls, flag
      end
    end
  end

  def test_status_is_no_longer_an_action
    with_server do |server|
      code, output, error = run_cli(["printers", "status", "7", "broken"], api_env(server))

      assert_equal 2, code
      assert_empty output
      assert_includes error, %(unknown action "status" for printers)
      assert_empty server.calls
    end
  end

  def test_the_resource_help_no_longer_lists_status
    code, output, error = run_cli(["printers", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    refute_includes output, "status:"
    refute_includes output, "drarctl printers status"
  end

  def test_update_with_status_calls_the_status_endpoint
    with_server do |server|
      code, _output, error = run_cli(["printers", "update", "7", "--status=updating"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal ["/api/user_printers/status/7"], server.calls.map(&.path)

      call = server.calls.last
      assert_equal "PUT", call.method
      assert_equal "/api/user_printers/status/7", call.path
      body = JSON.parse(call.body.not_nil!)
      assert_equal "updating", body["status"].as_s
    end
  end

  def test_delete_help_names_the_id_argument
    code, output, error = run_cli(["printers", "delete", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "Usage: drarctl printers delete <id> [flags]"
  end

  def test_update_help_names_the_id_argument
    code, output, error = run_cli(["printers", "update", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "Usage: drarctl printers update <id> [flags]"
  end

  def test_update_help_documents_only_status
    code, output, error = run_cli(["printers", "update", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "--status=STATUS"
    [
      "--name",
      "--x-size",
      "--y-size",
      "--z-size",
      "--type",
      "--manufacturer",
      "--model",
      "--filament-size",
      "--image-url",
      "--custom-name",
      "--printer-type",
      "--printer-manufacturer-id",
      "--printer-model-id",
      "--filament-size-id",
    ].each do |flag|
      refute_includes output, flag
    end
  end

  def test_update_rejects_an_unknown_status_before_the_api_call
    {"bogus", "online"}.each do |status|
      with_server do |server|
        code, output, error = run_cli(["printers", "update", "7", "--status=#{status}"], api_env(server))

        assert_equal 2, code
        assert_empty output
        assert_includes error, "--status must be one of working, updating, broken, maintenance"
        assert_empty server.calls
      end
    end
  end

  def test_update_rejects_an_empty_status_before_the_api_call
    with_server do |server|
      code, output, error = run_cli(["printers", "update", "7", "--status="], api_env(server))

      assert_equal 2, code
      assert_empty output
      assert_includes error, "--status needs a value"
      assert_empty server.calls
    end
  end

  def test_update_help_documents_every_status
    code, output, error = run_cli(["printers", "update", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "--status=STATUS"
    assert_includes output, "working, updating, broken, maintenance"
  end

  # The status values a `--status=STATUS` help line advertises.
  private def advertised_statuses(output : String) : Array(String)
    line = output.lines.find(&.includes?("--status=STATUS")).not_nil!
    open = line.index("(").not_nil!
    close = line.rindex(")").not_nil!
    line[open + 1...close].split(", ")
  end

  def test_list_and_update_help_advertise_the_same_statuses
    code, list_output, error = run_cli(["printers", "list", "--help"], no_env)

    assert_equal 0, code
    assert_empty error

    update_code, update_output, update_error = run_cli(["printers", "update", "--help"], no_env)

    assert_equal 0, update_code
    assert_empty update_error

    statuses = Drar::CLI::PrinterStatus::STATUSES
    assert_equal statuses, advertised_statuses(list_output)
    assert_equal statuses, advertised_statuses(update_output)
  end

  def test_update_accepts_every_printer_status
    ["working", "updating", "broken", "maintenance"].each do |status|
      with_server do |server|
        code, _output, error = run_cli(["printers", "update", "7", "--status=#{status}"], api_env(server))

        assert_equal 0, code, status
        assert_empty error, status
        assert_equal ["/api/user_printers/status/7"], server.calls.map(&.path), status

        call = server.calls.last
        assert_equal "PUT", call.method, status
        assert_equal "/api/user_printers/status/7", call.path, status
        body = JSON.parse(call.body.not_nil!)
        assert_equal status, body["status"].as_s, status
      end
    end
  end

  def test_delete_sends_a_delete_request
    with_server do |server|
      code, _output, error = run_cli(["printers", "delete", "7"], api_env(server))

      assert_equal 0, code
      assert_empty error

      call = server.calls.last
      assert_equal "DELETE", call.method
      assert_equal "#{Drar::Client::USER_PRINTERS_PATH}/7", call.path
    end
  end

  def test_delete_accepts_an_id_larger_than_int32
    with_server do |server|
      add_printer(server, 2147483648, "Big Id Printer")

      code, output, error = run_cli(["printers", "delete", "2147483648"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "2147483648"
      call = server.calls.last
      assert_equal "DELETE", call.method
      assert_equal "/api/user_printers/2147483648", call.path
      refute server.printer_records.any? { |entry| entry["id"]?.try(&.as_i64?) == 2147483648_i64 }
    end
  end

  def test_delete_refuses_an_id_that_is_not_a_positive_number_before_the_api_call
    ["0", "-1", "abc", "1.5"].each do |id|
      with_server do |server|
        code, output, error = run_cli(["printers", "delete", "--", id], api_env(server))

        assert_equal 2, code
        assert_empty output
        assert_equal "drarctl: printers delete id needs a positive number\n", error
        assert_empty server.calls
      end
    end
  end

  def test_update_refuses_an_id_that_is_not_a_positive_number_before_the_api_call
    ["0", "-1", "abc", "1.5"].each do |id|
      with_server do |server|
        code, output, error = run_cli(["printers", "update", "--status=working", "--", id], api_env(server))

        assert_equal 2, code
        assert_empty output
        assert_equal "drarctl: printers update id needs a positive number\n", error
        assert_empty server.calls
      end
    end
  end

  def test_manufacturers_list_reads_the_catalog
    with_server do |server|
      code, output, error = run_cli(["printer-manufacturers", "list"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 2 of 2 printer-manufacturers", output.lines.first
      assert_includes output, "Prusa"
    end
  end

  def test_models_list_can_be_filtered_by_manufacturer
    with_server do |server|
      server.printer_model_records.clear
      add_model(server, 10, "MK4", "FDM", 1, "Prusa")
      add_model(server, 11, "Mars", "SLA", 2, "Elegoo")

      code, output, error = run_cli(["printer-models", "list", "--manufacturer=1"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 1 of 1 printer-models", output.lines.first
      assert_includes output, "MK4"
      refute_includes output, "Mars"
      # An id is used as-is: the manufacturers catalog is never read.
      assert_equal [Drar::Client::PRINTER_MODELS_PATH], server.calls.map(&.path)
      assert_equal "1", last_params(server)["manufacturer"]?
    end
  end

  def test_models_list_resolves_a_manufacturer_name_case_insensitively
    {"Prusa", "prusa", "PRUSA"}.each do |name|
      with_server do |server|
        server.printer_model_records.clear
        add_model(server, 10, "MK4", "FDM", 1, "Prusa")

        code, output, error = run_cli(["printer-models", "list", "--manufacturer=#{name}"], api_env(server))

        assert_equal 0, code, name
        assert_empty error, name
        assert_equal "Showing 1 of 1 printer-models", output.lines.first, name
        assert_includes output, "MK4", name
        assert_equal [
          Drar::Client::PRINTER_MANUFACTURERS_PATH,
          Drar::Client::PRINTER_MODELS_PATH,
        ], server.calls.map(&.path), name
        assert_equal "1", last_params(server)["manufacturer"]?, name
      end
    end
  end

  def test_models_list_resolves_another_manufacturer_name_to_its_id
    with_server do |server|
      server.printer_model_records.clear
      add_model(server, 11, "Mars", "SLA", 2, "Elegoo")

      code, output, error = run_cli(["printer-models", "list", "--manufacturer=Elegoo"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "Mars"
      assert_equal [
        Drar::Client::PRINTER_MANUFACTURERS_PATH,
        Drar::Client::PRINTER_MODELS_PATH,
      ], server.calls.map(&.path)
      assert_equal "2", last_params(server)["manufacturer"]?
    end
  end

  def test_models_list_treats_an_unknown_manufacturer_name_as_no_match
    with_server do |server|
      code, output, error = run_cli(["printer-models", "list", "--manufacturer=Nope"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 0 of 0 printer-models", output.lines.first
      refute_includes output, "MK4"
      # The catalog is read, but no /models path is called for an unknown name.
      assert_equal [Drar::Client::PRINTER_MANUFACTURERS_PATH], server.calls.map(&.path)
    end
  end

  def test_models_list_treats_a_non_numeric_manufacturer_as_a_name
    with_server do |server|
      code, output, error = run_cli(["printer-models", "list", "--manufacturer=abc"], api_env(server))

      # `abc` is a name, not an invalid id: it is simply not in the catalog.
      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 0 of 0 printer-models", output.lines.first
      assert_equal [Drar::Client::PRINTER_MANUFACTURERS_PATH], server.calls.map(&.path)
    end
  end

  def test_models_list_rejects_an_empty_manufacturer_before_the_api_call
    with_server do |server|
      code, output, error = run_cli(["printer-models", "list", "--manufacturer="], api_env(server))

      assert_equal 2, code
      assert_empty output
      assert_includes error, "--manufacturer needs a value"
      assert_empty server.calls
    end
  end

  def test_models_list_rejects_non_positive_or_overflow_manufacturer_ids_before_the_api_call
    ["0", "-1", "9223372036854775808"].each do |value|
      with_server do |server|
        code, output, error = run_cli(["printer-models", "list", "--manufacturer=#{value}"], api_env(server))

        assert_equal 2, code, value
        assert_empty output, value
        assert_includes error, "--manufacturer needs a positive number", value
        assert_empty server.calls, value
      end
    end
  end

  def test_models_list_accepts_manufacturer_ids_beyond_int32
    with_server do |server|
      server.printer_model_records.clear
      add_model(server, 10, "Big Model", "FDM", 2147483648_i64, "Big")

      code, output, error = run_cli(["printer-models", "list", "--manufacturer=2147483648"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "Big Model"
      # A numeric id is still used as-is, without reading the catalog.
      assert_equal [Drar::Client::PRINTER_MODELS_PATH], server.calls.map(&.path)
      assert_equal "2147483648", last_params(server)["manufacturer"]?
    end
  end

  def test_models_list_no_longer_accepts_the_old_manufacturer_id_flags
    ["--manufacturer-id=1", "--manufacture-id=1"].each do |flag|
      with_server do |server|
        code, output, error = run_cli(["printer-models", "list", flag], api_env(server))

        assert_equal 2, code, flag
        assert_empty output, flag
        assert_includes error, flag.split('=').first, flag
        assert_empty server.calls, flag
      end
    end
  end

  def test_models_list_search_matches_the_manufacturer_name
    {"--query=Prusa", "--search=Prusa", "--query=prusa"}.each do |flag|
      with_server do |server|
        server.printer_model_records.clear
        add_model(server, 10, "MK4", "FDM", 1, "Prusa")

        code, output, error = run_cli(["printer-models", "list", flag], api_env(server))

        assert_equal 0, code, flag
        assert_empty error, flag
        assert_equal "Showing 1 of 1 printer-models", output.lines.first, flag
        assert_includes output, "MK4", flag
        assert_equal flag.split('=').last, last_params(server)["q"]?, flag
      end
    end
  end

  def test_models_list_search_matches_another_manufacturer_name
    with_server do |server|
      server.printer_model_records.clear
      add_model(server, 11, "Mars", "SLA", 2, "Elegoo")

      code, output, error = run_cli(["printer-models", "list", "--query=Elegoo"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 1 of 1 printer-models", output.lines.first
      assert_equal "Elegoo", last_params(server)["q"]?
    end
  end

  def test_models_list_search_still_matches_the_model_name
    with_server do |server|
      server.printer_model_records.clear
      add_model(server, 10, "MK4", "FDM", 1, "Prusa")
      add_model(server, 11, "Mars", "SLA", 2, "Elegoo")

      code, output, error = run_cli(["printer-models", "list", "--query=MK4"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 1 of 1 printer-models", output.lines.first
      assert_includes output, "MK4"
      refute_includes output, "Mars"
      assert_equal "MK4", last_params(server)["q"]?
    end
  end

  def test_models_list_search_matches_the_manufacturer_name_with_a_numeric_filter
    with_server do |server|
      server.printer_model_records.clear
      add_model(server, 10, "MK4", "FDM", 1, "Prusa")
      add_model(server, 11, "Mars", "SLA", 2, "Elegoo")

      code, output, error = run_cli(
        ["printer-models", "list", "--manufacturer=1", "--query=Prusa"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 1 of 1 printer-models", output.lines.first
      params = last_params(server)
      assert_equal "1", params["manufacturer"]?
      assert_equal "Prusa", params["q"]?
    end
  end

  def test_models_list_search_does_not_match_another_manufacturer_with_a_numeric_filter
    with_server do |server|
      server.printer_model_records.clear
      add_model(server, 10, "MK4", "FDM", 1, "Prusa")
      add_model(server, 11, "Mars", "SLA", 2, "Elegoo")

      code, output, error = run_cli(
        ["printer-models", "list", "--manufacturer=1", "--query=Elegoo"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 0 of 0 printer-models", output.lines.first
    end
  end

  def test_models_list_search_matches_the_manufacturer_name_when_filtering_by_name
    with_server do |server|
      server.printer_model_records.clear
      add_model(server, 11, "Mars", "SLA", 2, "Elegoo")

      code, output, error = run_cli(
        ["printer-models", "list", "--manufacturer=Elegoo", "--query=Elegoo"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 1 of 1 printer-models", output.lines.first
      assert_equal "2", last_params(server)["manufacturer"]?
      assert_equal "Elegoo", last_params(server)["q"]?
    end
  end

  def test_models_list_with_an_explicit_manufacturer_requires_credentials
    ["--manufacturer=1", "--manufacturer=Prusa"].each do |flag|
      code, output, error = run_cli(["printer-models", "list", flag], no_env)

      assert_equal 4, code, flag
      assert_empty output, flag
      refute_empty error, flag
    end
  end

  def test_models_list_shows_each_models_manufacturer_and_filament_size
    with_server do |server|
      server.printer_model_records.clear
      add_model(server, 10, "MK4", "FDM", 1, "Prusa", 1, "1.75")
      add_model(server, 11, "Mars", "SLA", 2, "Elegoo", 2, "2.85")

      code, output, error = run_cli(["printer-models", "list"], api_env(server))

      assert_equal 0, code
      assert_empty error
      header = output.lines[1]
      assert_includes header, "MANUFACTURER"
      assert_includes header, "FILAMENT_SIZE"
      assert_includes output, "Prusa"
      assert_includes output, "Elegoo"
      assert_includes output, "1.75"
      assert_includes output, "2.85"

      code, output, error = run_cli(
        ["printer-models", "list", "--format=json"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      parsed = JSON.parse(output).as_a
      assert_equal %w[id name manufacturer type size filament_size], parsed.first.as_h.keys
      assert_equal "Prusa", parsed.first["manufacturer"].as_s
      assert_equal "Elegoo", parsed.last["manufacturer"].as_s
      assert_equal "1.75", parsed.first["filament_size"].as_s
      assert_equal "2.85", parsed.last["filament_size"].as_s
    end
  end

  def test_models_list_in_color_styles_id_and_manufacturer
    with_server do |server|
      server.printer_model_records.clear
      add_model(server, 10, "MK4", "FDM", 1, "Prusa", 1, "1.75")

      code, output, error = run_cli(["printer-models", "list", "--color"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "#{ACCENT}10#{RESET}"
      assert_includes output, "#{ACCENT}Prusa#{RESET}"
      assert_includes output, "MK4"
      refute_includes output, "#{ACCENT}MK4#{RESET}"
      refute_includes output, "#{ACCENT}1.75#{RESET}"
    end
  end

  def test_models_and_manufacturers_plain_output_has_no_ansi_escapes
    with_server do |server|
      ["printer-models", "printer-manufacturers"].each do |resource|
        code, output, error = run_cli([resource, "list", "--no-color"], api_env(server))

        assert_equal 0, code, resource
        assert_empty error, resource
        refute_includes output, "\e[", resource
      end
    end
  end

  def test_models_list_leaves_unknown_manufacturer_and_filament_size_blank
    with_server do |server|
      server.printer_model_records.clear
      add_model(server, 10, "MK4")

      code, output, error = run_cli(["printer-models", "list"], api_env(server))

      assert_equal 0, code
      assert_empty error
      header = output.lines[1]
      assert_includes header, "MANUFACTURER"
      assert_includes header, "FILAMENT_SIZE"
      refute_includes output, "Prusa"

      code, output, error = run_cli(
        ["printer-models", "list", "--format=json"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      first = JSON.parse(output).as_a.first
      assert_nil first["manufacturer"]
      assert_nil first["filament_size"]
    end
  end

  def test_models_list_displays_a_numeric_printer_type_as_its_name
    with_server do |server|
      server.printer_model_records.clear
      add_model(server, 10, "MK4", "0")

      code, output, error = run_cli(["printer-models", "list"], api_env(server))

      assert_equal 0, code
      assert_empty error
      row = output.lines.find(&.includes?("MK4")).not_nil!
      assert_includes row, "FDM"

      code, output, error = run_cli(["printer-models", "list", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "FDM", JSON.parse(output).as_a.first["type"].as_s
    end
  end

  def test_models_list_reads_a_real_shaped_catalog_record
    with_server do |server|
      server.printer_model_records.clear
      server.printer_model_records << JSON.parse({
        "id"                   => 2,
        "name"                 => "Anycubic Kobra Max",
        "x_size"               => 450,
        "y_size"               => 400,
        "z_size"               => 400,
        "printer_type"         => "FDM",
        "image_url"            => "https://example.test/kobra.png",
        "filament_size"        => {"id" => 3, "size" => "1.75"},
        "printer_manufacturer" => {"id" => 2, "name" => "Anycubic"},
      }.to_json)

      code, output, error = run_cli(["printer-models", "list"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "/api/printers/models", server.calls.last.path
      assert_equal "30", last_params(server)["limit"]?
      header = output.lines[1]
      assert_includes header, "MANUFACTURER"
      assert_includes header, "FILAMENT_SIZE"
      assert_includes output, "Anycubic"
      assert_includes output, "1.75"

      code, output, error = run_cli(
        ["printer-models", "list", "--format=json"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      parsed = JSON.parse(output).as_a.first
      assert_equal "Anycubic", parsed["manufacturer"].as_s
      assert_equal "1.75", parsed["filament_size"].as_s?
      assert_equal "FDM", parsed["type"].as_s
      assert_equal "450x400x400", parsed["size"].as_s
    end
  end

  def test_models_list_summarizes_a_multi_page_catalog
    with_server do |server|
      seed_real_models(server, 376)

      code, output, error = run_cli(["printer-models", "list"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "limit=30", server.calls.last.query
      assert_equal "Showing 30 of 376 printer-models", output.lines.first
    end
  end

  def test_models_list_query_reads_the_global_endpoint
    with_server do |server|
      server.printer_model_records.clear
      add_model(server, 10, "MK4", "FDM", 1, "Prusa")

      code, output, error = run_cli(["printer-models", "list", "--query=Prusa"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 1 of 1 printer-models", output.lines.first
      assert_equal [Drar::Client::PRINTER_MODELS_PATH], server.calls.map(&.path)
      assert_equal "Prusa", last_params(server)["q"]?
    end
  end

  def test_models_list_manufacturer_and_type_filters_send_both
    with_server do |server|
      server.printer_model_records.clear
      add_model(server, 10, "MK4", "FDM", 1, "Prusa")

      code, output, error = run_cli(
        ["printer-models", "list", "--manufacturer=Prusa", "--type=FDM"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 1 of 1 printer-models", output.lines.first
      assert_equal [
        Drar::Client::PRINTER_MANUFACTURERS_PATH,
        Drar::Client::PRINTER_MODELS_PATH,
      ], server.calls.map(&.path)
      params = last_params(server)
      assert_equal "1", params["manufacturer"]?
      assert_equal "0", params["type"]?
    end
  end

  def test_list_can_be_filtered_by_status
    with_server do |server|
      code, output, error = run_cli(["printers", "list", "--status=working"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 1 of 1 printers", output.lines.first
      assert_includes output, "working"
      refute_includes output, "maintenance"
    end
  end

  def test_list_can_be_filtered_by_type
    with_server do |server|
      code, output, error = run_cli(["printers", "list", "--type=FDM"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 1 of 1 printers", output.lines.first
      assert_includes output, "Workshop"
      refute_includes output, "Elegoo Mars"
    end
  end

  def test_list_can_be_filtered_by_manufacturer
    with_server do |server|
      code, output, error = run_cli(["printers", "list", "--manufacturer=Prusa"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 1 of 1 printers", output.lines.first
      assert_includes output, "Workshop"
      refute_includes output, "Elegoo Mars"
    end
  end

  def test_list_manufacturer_name_is_case_insensitive
    {"Prusa", "prusa", "PRUSA"}.each do |name|
      with_server do |server|
        code, output, error = run_cli(["printers", "list", "--manufacturer=#{name}"], api_env(server))

        assert_equal 0, code, name
        assert_empty error, name
        assert_equal "Showing 1 of 1 printers", output.lines.first, name
        assert_includes output, "Workshop", name
        refute_includes output, "Elegoo Mars", name
      end
    end
  end

  def test_list_manufacturer_accepts_an_id
    with_server do |server|
      code, output, error = run_cli(["printers", "list", "--manufacturer=1"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 1 of 1 printers", output.lines.first
      assert_includes output, "Workshop"
      refute_includes output, "Elegoo Mars"
    end
  end

  def test_list_manufacturer_id_matches_a_nested_manufacturer_id
    with_server do |server|
      server.printer_records << JSON.parse({
        "id"                   => 11,
        "name"                 => "Elegoo Test",
        "status"               => "working",
        "printer_type"         => 1,
        "printer_manufacturer" => {"id" => 2, "name" => "Elegoo"},
        "x_size"               => 120,
        "y_size"               => 68,
        "z_size"               => 150,
      }.to_json)

      code, output, error = run_cli(["printers", "list", "--manufacturer=2", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal ["11"], listed_ids(output)
    end
  end

  def test_list_manufacturer_id_matches_a_flat_manufacturer_id
    with_server do |server|
      server.printer_records.clear
      server.printer_records << JSON.parse({
        "id"                      => 12,
        "name"                    => "Flat Manufacturer Printer",
        "status"                  => "working",
        "printer_type"            => 0,
        "printer_manufacturer_id" => 2,
      }.to_json)

      code, output, error = run_cli(["printers", "list", "--manufacturer=2", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal ["12"], listed_ids(output)
    end
  end

  def test_list_applies_a_local_filter_before_the_limit
    with_server do |server|
      server.printer_records.clear
      server.printer_records << JSON.parse({
        "id"                   => 21,
        "name"                 => "Prusa One",
        "status"               => "working",
        "printer_type"         => 0,
        "printer_manufacturer" => {"name" => "Prusa"},
      }.to_json)
      server.printer_records << JSON.parse({
        "id"                   => 22,
        "name"                 => "Prusa Two",
        "status"               => "working",
        "printer_type"         => 0,
        "printer_manufacturer" => {"name" => "Prusa"},
      }.to_json)
      server.printer_records << JSON.parse({
        "id"                   => 23,
        "name"                 => "Elegoo One",
        "status"               => "working",
        "printer_type"         => 1,
        "printer_manufacturer" => {"name" => "Elegoo"},
      }.to_json)

      code, output, error = run_cli(["printers", "list", "--manufacturer=Prusa", "--limit=1"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 1 of 2 printers", output.lines.first
      assert_equal 1, output.lines.size - 3
    end
  end

  def test_list_manufacturer_with_an_unknown_positive_id_is_empty
    with_server do |server|
      code, output, error = run_cli(["printers", "list", "--manufacturer=999"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 0 of 0 printers\nNo records.\n", output
    end
  end

  def test_list_rejects_non_positive_manufacturer_ids_before_the_api_call
    ["0", "-1"].each do |value|
      with_server do |server|
        code, output, error = run_cli(["printers", "list", "--manufacturer=#{value}"], api_env(server))

        assert_equal 2, code, value
        assert_empty output, value
        assert_includes error, "--manufacturer needs a positive number", value
        assert_empty server.calls, value
      end
    end
  end

  def test_list_type_accepts_names_case_insensitively_and_ids
    {
      "FDM" => "Workshop",
      "fdm" => "Workshop",
      "0"   => "Workshop",
      "SLA" => "Elegoo Mars",
      "sla" => "Elegoo Mars",
      "1"   => "Elegoo Mars",
    }.each do |value, expected|
      with_server do |server|
        code, output, error = run_cli(["printers", "list", "--type=#{value}"], api_env(server))

        assert_equal 0, code, value
        assert_empty error, value
        assert_equal "Showing 1 of 1 printers", output.lines.first, value
        assert_includes output, expected, value
      end
    end
  end

  def test_list_type_sla_forwards_the_canonical_printer_type
    with_server do |server|
      code, output, error = run_cli(["printers", "list", "--type=SLA", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal ["9"], listed_ids(output)
      assert_equal "page=1&per_page=100&printer_type=SLA", server.calls.last.query
    end
  end

  def test_list_type_fdm_forwards_the_canonical_printer_type
    with_server do |server|
      code, output, error = run_cli(["printers", "list", "--type=FDM", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal ["7"], listed_ids(output)
      assert_equal "page=1&per_page=100&printer_type=FDM", server.calls.last.query
    end
  end

  def test_list_type_ids_are_forwarded_as_the_canonical_names
    {
      "1" => {"SLA", "9"},
      "0" => {"FDM", "7"},
    }.each do |value, expected|
      canonical, id = expected

      with_server do |server|
        code, output, error = run_cli(["printers", "list", "--type=#{value}", "--format=json"], api_env(server))

        assert_equal 0, code, value
        assert_empty error, value
        assert_equal [id], listed_ids(output), value
        assert_equal "page=1&per_page=100&printer_type=#{canonical}", server.calls.last.query, value
      end
    end
  end

  def test_list_type_lowercase_name_is_forwarded_canonicalized
    with_server do |server|
      code, output, error = run_cli(["printers", "list", "--type=sla", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal ["9"], listed_ids(output)
      assert_equal "page=1&per_page=100&printer_type=SLA", server.calls.last.query
    end
  end

  def test_list_type_and_sort_forward_the_sort_before_the_type_filter
    with_server do |server|
      code, output, error = run_cli(
        ["printers", "list", "--type=SLA", "--sort=-name", "--format=json"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal ["9"], listed_ids(output)
      assert_equal "page=1&per_page=100&sort=-name&printer_type=SLA", server.calls.last.query
    end
  end

  def test_list_rejects_an_unknown_type_without_calling_the_api
    with_server do |server|
      code, output, error = run_cli(["printers", "list", "--type=resin"], api_env(server))

      assert_equal 2, code
      assert_empty output
      assert_includes error, "--type must be one of FDM, SLA"
      assert_empty server.calls
    end
  end

  def test_models_list_type_accepts_names_case_insensitively_and_ids
    {
      "FDM" => "0",
      "fdm" => "0",
      "0"   => "0",
      "SLA" => "1",
      "sla" => "1",
      "1"   => "1",
    }.each do |value, id|
      with_server do |server|
        server.printer_model_records.clear
        add_model(server, 10, "MK4", "FDM")
        add_model(server, 12, "Mars", "SLA")

        code, output, error = run_cli(["printer-models", "list", "--type=#{value}"], api_env(server))

        assert_equal 0, code, value
        assert_empty error, value
        assert_equal id, last_params(server)["type"]?, value
        if id == "0"
          assert_includes output, "MK4", value
          refute_includes output, "Mars", value
        else
          assert_includes output, "Mars", value
          refute_includes output, "MK4", value
        end
      end
    end
  end

  def test_models_list_can_be_filtered_by_type
    with_server do |server|
      server.printer_model_records.clear
      add_model(server, 10, "MK4", "FDM")
      add_model(server, 11, "Mini", "FDM")
      add_model(server, 12, "Mars", "SLA")

      code, output, error = run_cli(["printer-models", "list", "--type=FDM"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 2 of 2 printer-models", output.lines.first
      assert_includes output, "MK4"
      assert_includes output, "Mini"
      refute_includes output, "Mars"
      assert_equal [Drar::Client::PRINTER_MODELS_PATH], server.calls.map(&.path)
      assert_equal "0", last_params(server)["type"]?

      server.calls.clear
      code, output, error = run_cli(["printer-models", "list", "--type=SLA"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 1 of 1 printer-models", output.lines.first
      assert_includes output, "Mars"
      refute_includes output, "MK4"
      assert_equal [Drar::Client::PRINTER_MODELS_PATH], server.calls.map(&.path)
      assert_equal "1", last_params(server)["type"]?
    end
  end

  def test_models_list_type_filter_with_no_match_is_empty
    with_server do |server|
      server.printer_model_records.clear
      add_model(server, 10, "MK4", "FDM")

      code, output, error = run_cli(["printer-models", "list", "--type=SLA"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 0 of 0 printer-models\nNo records.\n", output
    end
  end

  def test_list_rejects_an_unknown_status_before_the_api_call
    {"bogus", "online"}.each do |status|
      with_server do |server|
        code, output, error = run_cli(["printers", "list", "--status=#{status}"], api_env(server))

        assert_equal 2, code
        assert_empty output
        assert_includes error, "--status must be one of working, updating, broken, maintenance"
        assert_empty server.calls
      end
    end
  end

  def test_list_rejects_an_unknown_type_before_the_api_call
    {"bogus", "resin", "2"}.each do |type|
      with_server do |server|
        code, output, error = run_cli(["printers", "list", "--type=#{type}"], api_env(server))

        assert_equal 2, code
        assert_empty output
        assert_includes error, "--type must be one of FDM, SLA"
        assert_empty server.calls
      end
    end
  end

  def test_list_rejects_an_empty_manufacturer_before_the_api_call
    with_server do |server|
      code, output, error = run_cli(["printers", "list", "--manufacturer="], api_env(server))

      assert_equal 2, code
      assert_empty output
      assert_includes error, "--manufacturer needs a value"
      assert_empty server.calls
    end
  end

  def test_list_rejects_empty_status_and_type_before_the_api_call
    [
      {"--status=", "--status needs a value"},
      {"--type=", "--type needs a value"},
    ].each do |flag, message|
      with_server do |server|
        code, output, error = run_cli(["printers", "list", flag], api_env(server))

        assert_equal 2, code
        assert_empty output
        assert_includes error, message
        assert_empty server.calls
      end
    end
  end

  def test_models_list_rejects_an_unknown_type_before_the_api_call
    {"bogus", "resin", "2"}.each do |type|
      with_server do |server|
        code, output, error = run_cli(["printer-models", "list", "--type=#{type}"], api_env(server))

        assert_equal 2, code
        assert_empty output
        assert_includes error, "--type must be one of FDM, SLA"
        assert_empty server.calls
      end
    end
  end

  def test_models_list_rejects_an_empty_type_before_the_api_call
    with_server do |server|
      code, output, error = run_cli(["printer-models", "list", "--type="], api_env(server))

      assert_equal 2, code
      assert_empty output
      assert_includes error, "--type needs a value"
      assert_empty server.calls
    end
  end

  def test_catalog_filter_errors_are_rejected_with_web
    [
      {["printers", "list", "--status=bogus"], "--status must be one of working, updating, broken, maintenance"},
      {["printers", "list", "--status="], "--status needs a value"},
      {["printers", "list", "--type=resin"], "--type must be one of FDM, SLA"},
      {["printers", "list", "--type="], "--type needs a value"},
      {["printers", "list", "--manufacturer="], "--manufacturer needs a value"},
      {["printer-models", "list", "--type=resin"], "--type must be one of FDM, SLA"},
      {["printer-models", "list", "--type="], "--type needs a value"},
      {["printer-models", "list", "--manufacturer="], "--manufacturer needs a value"},
      {["printer-models", "list", "--manufacturer=0"], "--manufacturer needs a positive number"},
      {["printer-models", "list", "--manufacturer=-1"], "--manufacturer needs a positive number"},
      {["printer-models", "list", "--manufacturer=9223372036854775808"], "--manufacturer needs a positive number"},
    ].each do |args, message|
      with_server do |server|
        code, output, error = run_cli(args + ["--web"], api_env(server))

        assert_equal 2, code
        assert_empty output
        assert_includes error, message
        assert_empty server.calls
      end
    end
  end

  def test_list_help_documents_catalog_filters
    code, output, error = run_cli(["printers", "list", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "--status=STATUS"
    assert_includes output, "working, updating, broken, maintenance"
    assert_includes output, "--type=ID|NAME"
    assert_includes output, "FDM or SLA"
    assert_includes output, "--manufacturer=ID|NAME"
    assert_includes output, "Filter by manufacturer id or name"

    code, output, error = run_cli(["printer-models", "list", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "--type=ID|NAME"
    assert_includes output, "FDM or SLA"
    assert_includes output, "--manufacturer=ID|NAME"
    assert_includes output, "Filter by manufacturer id or name"
    assert_includes output, "--query=TEXT"
    assert_includes output, "--search=TEXT"
    assert_includes output, "-S"
    assert_includes output, "--sort=SORT"
    assert_includes output, "--since=ID"
    assert_includes output, "--limit=N"
    assert_includes output, "--web"
    refute_includes output, "--page"
    refute_includes output, "--manufacturer-id"
    refute_includes output, "--manufacture-id"
  end

  def test_local_filters_find_a_printer_on_a_later_api_page
    with_server do |server|
      seed_printer_pages(server, 104)
      add_detailed_printer(server, 105, "Aardvark Target", "broken", 1, "Elegoo")

      ["--status=broken", "--type=SLA", "--manufacturer=Elegoo"].each do |flag|
        code, output, error = run_cli(["printers", "list", flag], api_env(server))

        assert_equal 0, code
        assert_empty error
        assert_equal "Showing 1 of 1 printers", output.lines.first
        assert_includes output, "Aardvark Target"
        refute_includes output, "Printer 1"
      end
    end
  end

  def test_local_search_finds_a_printer_on_a_later_api_page
    with_server do |server|
      seed_printer_pages(server, 104)
      add_detailed_printer(server, 105, "Aardvark Target", "working", 0, "Prusa")

      ["--query=aardvark", "--search=aardvark"].each do |flag|
        code, output, error = run_cli(["printers", "list", flag], api_env(server))

        assert_equal 0, code
        assert_empty error
        assert_equal "Showing 1 of 1 printers", output.lines.first
        assert_includes output, "Aardvark Target"
        refute_includes output, "Printer 1"
      end
    end
  end

  def test_local_filter_scans_all_pages_at_the_maximum_page_size
    with_server do |server|
      seed_printer_pages(server, 104)
      add_detailed_printer(server, 105, "Aardvark Target", "broken", 1, "Elegoo")

      code, output, error = run_cli(
        ["printers", "list", "--status=broken", "--limit=1"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 1 of 1 printers", output.lines.first
      assert_includes output, "Aardvark Target"
      assert_equal ["page=1&per_page=100", "page=2&per_page=100"], queries(server)
    end
  end

  def test_local_filter_slices_from_the_start_with_only_the_limit
    with_server do |server|
      seed_printer_pages(server, 104)
      early = server.printer_records[4]
      early.as_h["name"] = JSON::Any.new("Early Broken")
      early.as_h["status"] = JSON::Any.new("broken")
      add_detailed_printer(server, 105, "Late Broken", "broken", 1, "Elegoo")

      code, output, error = run_cli(
        ["printers", "list", "--status=broken", "--limit=2"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 2 of 2 printers", output.lines.first
      assert_includes output, "Early Broken"
      assert_includes output, "Late Broken"
      assert_equal ["page=1&per_page=100", "page=2&per_page=100"], queries(server)
    end
  end

  def test_sort_with_a_local_filter_carries_it_on_every_page
    with_server do |server|
      seed_printer_pages(server, 104)
      early = server.printer_records[4]
      early.as_h["name"] = JSON::Any.new("Zebra Broken")
      early.as_h["status"] = JSON::Any.new("broken")
      add_detailed_printer(server, 105, "Aardvark Broken", "broken", 1, "Elegoo")

      [
        ["--status=broken"],
        ["--query=broken"],
        ["--search=broken"],
        ["-S", "broken"],
      ].each do |filter|
        server.calls.clear
        code, output, error = run_cli(
          ["printers", "list"] + filter + ["--sort=name", "--limit=1"],
          api_env(server),
        )

        assert_equal 0, code, filter.join(" ")
        assert_empty error, filter.join(" ")
        assert_equal "Showing 1 of 2 printers", output.lines.first, filter.join(" ")
        assert_includes output, "Aardvark Broken", filter.join(" ")
        refute_includes output, "Zebra Broken", filter.join(" ")
        assert_equal(
          ["page=1&per_page=100&sort=name", "page=2&per_page=100&sort=name"],
          queries(server),
          filter.join(" "),
        )
      end
    end
  end

  def test_sort_without_a_local_filter_reads_one_page
    with_server do |server|
      seed_printer_pages(server, 104)
      add_detailed_printer(server, 105, "Aardvark Target", "working", 0, "Prusa")

      code, output, error = run_cli(["printers", "list", "--sort=name", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal ["page=1&per_page=30&sort=name"], queries(server)
      assert_equal "105", listed_ids(output).first

      server.calls.clear
      code, output, error = run_cli(
        ["printers", "list", "--sort=id", "--limit=10", "--format=json"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal ["page=1&per_page=10&sort=id"], queries(server)
      assert_equal "1", listed_ids(output).first
    end
  end

  def test_sort_forwards_the_marten_value
    {
      "--sort=name"     => "name",
      "--sort=-name"    => "-name",
      "--sort=name,-id" => "name,-id",
    }.each do |flag, expected|
      with_server do |server|
        code, _output, error = run_cli(["printers", "list", flag], api_env(server))

        assert_equal 0, code, flag
        assert_empty error, flag
        assert_equal expected, last_params(server)["sort"]?, flag
      end
    end
  end

  def test_sort_forwards_multiple_keys_as_one_query_parameter
    with_server do |server|
      code, _output, error = run_cli(["printers", "list", "--sort=name,-id"], api_env(server))

      assert_equal 0, code
      assert_empty error
      params = URI::Params.parse(server.calls.last.query || "").to_a
      assert_equal [{"sort", "name,-id"}], params.select { |name, _| name == "sort" }
    end
  end

  def test_sort_maps_display_keys_to_api_columns
    {
      "id"           => "id",
      "name"         => "name",
      "model"        => "printer_model_id",
      "manufacturer" => "printer_manufacturer_id",
      "type"         => "printer_type",
      "status"       => "status",
    }.each do |field, column|
      with_server do |server|
        code, _output, error = run_cli(["printers", "list", "--sort=#{field}"], api_env(server))

        assert_equal 0, code, field
        assert_empty error, field
        assert_equal "page=1&per_page=30&sort=#{column}", queries(server).last, field
      end
    end
  end

  def test_sort_maps_display_keys_and_keeps_the_descending_prefix
    {
      "model"        => "printer_model_id",
      "manufacturer" => "printer_manufacturer_id",
      "type"         => "printer_type",
    }.each do |field, column|
      with_server do |server|
        code, _output, error = run_cli(["printers", "list", "--sort=-#{field}"], api_env(server))

        assert_equal 0, code, field
        assert_empty error, field
        assert_equal "-#{column}", last_params(server)["sort"]?, field
      end
    end
  end

  def test_list_shows_the_api_order_without_re_sorting
    with_server do |server|
      add_printer(server, 40, "Zebra")

      code, output, error = run_cli(
        ["printers", "list", "--format=json", "--sort=-name"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      # The API sorts by its own raw name column descending:
      # Zebra, Prusa MK4, Elegoo Mars.
      assert_equal ["40", "7", "9"], relative_order(output, ["40", "7", "9"])
    end
  end

  def test_query_narrowing_keeps_the_api_order
    with_server do |server|
      server.printer_records << JSON.parse(%({"id": 50, "name": "Server First", "custom_name": "Zulu"}))
      server.printer_records << JSON.parse(%({"id": 51, "name": "Server Last", "custom_name": "Alpha"}))

      code, output, error = run_cli(
        ["printers", "list", "--format=json", "--query=l", "--sort=-name"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      # The API returns Server Last before Server First; narrowing must not
      # re-sort them by their display names (Alpha before Zulu).
      assert_equal ["51", "50"], relative_order(output, ["51", "50"])
    end
  end

  def test_fake_server_sorts_printers_before_paginating
    with_server do |server|
      server.printer_records.clear
      [
        {"id" => 1, "name" => "Charlie"},
        {"id" => 2, "name" => "Alpha"},
        {"id" => 3, "name" => "Bravo"},
      ].each { |record| server.printer_records << JSON.parse(record.to_json) }

      first = server.client.printers(page: 1, per_page: 2, filters: {"sort" => "name"})
      second = server.client.printers(page: 2, per_page: 2, filters: {"sort" => "name"})

      assert_equal ["Alpha", "Bravo"], first.records.map(&.["name"].as_s)
      assert_equal ["Charlie"], second.records.map(&.["name"].as_s)
      assert_equal 3, first.total_count
    end
  end

  def test_fake_server_sort_compares_numbers_numerically
    with_server do |server|
      server.printer_records.clear
      [10, 2, 30].each_with_index do |value, index|
        server.printer_records << JSON.parse({"id" => index + 1, "printer_model_id" => value}.to_json)
      end

      page = server.client.printers(page: 1, per_page: 10, filters: {"sort" => "printer_model_id"})

      assert_equal [2_i64, 10_i64, 30_i64], page.records.map(&.["printer_model_id"].as_i)
    end
  end

  def test_fake_server_sort_compares_text_ignoring_case
    with_server do |server|
      server.printer_records.clear
      ["apple", "Banana", "cherry"].each_with_index do |name, index|
        server.printer_records << JSON.parse({"id" => index + 1, "name" => name}.to_json)
      end

      page = server.client.printers(page: 1, per_page: 10, filters: {"sort" => "name"})

      # A case-sensitive sort would put "Banana" first.
      assert_equal ["apple", "Banana", "cherry"], page.records.map(&.["name"].as_s)
    end
  end

  def test_fake_server_sort_keeps_ties_in_original_order_both_directions
    with_server do |server|
      server.printer_records.clear
      [20, 21, 22].each do |id|
        server.printer_records << JSON.parse({"id" => id, "status" => "tie"}.to_json)
      end

      ["status", "-status"].each do |sort|
        page = server.client.printers(page: 1, per_page: 10, filters: {"sort" => sort})

        assert_equal [20, 21, 22], page.records.map(&.["id"].as_i)
      end
    end
  end

  def test_fake_server_sort_puts_nils_last_ascending_and_first_descending
    with_server do |server|
      server.printer_records.clear
      server.printer_records << JSON.parse(%({"id": 1, "name": "Beta"}))
      server.printer_records << JSON.parse(%({"id": 2, "name": null}))
      server.printer_records << JSON.parse(%({"id": 3, "name": "Alpha"}))

      ascending = server.client.printers(page: 1, per_page: 10, filters: {"sort" => "name"})
      assert_equal [3, 1, 2], ascending.records.map(&.["id"].as_i)

      descending = server.client.printers(page: 1, per_page: 10, filters: {"sort" => "-name"})
      assert_equal [2, 1, 3], descending.records.map(&.["id"].as_i)
    end
  end

  def test_fake_server_sort_applies_only_to_printers
    with_server do |server|
      server.request_records.clear
      server.request_records << JSON.parse(%({"id": 1, "product": {"name_uk": "Zebra"}}))
      server.request_records << JSON.parse(%({"id": 2, "product": {"name_uk": "Alpha"}}))

      page = server.client.requests(page: 1, per_page: 10, filters: {"sort" => "-id"})

      # Requests ignore sort, so the descending id sort must not apply.
      assert_equal [1, 2], page.records.map(&.["id"].as_i)
    end
  end

  # Asserts *before* is listed above *after* in *output*.
  private def assert_ordered(output : String, before : String, after : String) : Nil
    first = output.index(before)
    second = output.index(after)

    assert first, "the output does not list #{before}"
    assert second, "the output does not list #{after}"
    assert first.not_nil! < second.not_nil!, "#{before} should be listed above #{after}"
  end

  # Appends a printer with *id*, *name* and *status* to the fake server.
  private def add_printer(
    server : Drar::Fake::Server,
    id : Int,
    name : String,
    status : String = "working",
  ) : Nil
    server.printer_records << JSON.parse({
      "id"     => id,
      "name"   => name,
      "status" => status,
    }.to_json)
  end

  # Appends a manufacturer with *id* and *name* to the fake server.
  private def add_manufacturer(server : Drar::Fake::Server, id : Int, name : String) : Nil
    server.printer_manufacturer_records << JSON.parse({
      "id"   => id,
      "name" => name,
    }.to_json)
  end

  # Appends a printer model with *id*, *name* and *type*, optionally made by the
  # manufacturer *manufacturer_id* named *manufacturer_name* and taking the
  # filament size *filament_size_id* named *filament_size_name*.
  private def add_model(
    server : Drar::Fake::Server,
    id : Int,
    name : String,
    type : String = "FDM",
    manufacturer_id : Int64? = nil,
    manufacturer_name : String? = nil,
    filament_size_id : Int64? = nil,
    filament_size_name : String? = nil,
  ) : Nil
    record = JSON.parse({
      "id"           => id,
      "name"         => name,
      "printer_type" => type,
      "x_size"       => 250,
      "y_size"       => 210,
      "z_size"       => 220,
    }.to_json)

    if manufacturer_id
      record.as_h["printer_manufacturer_id"] = JSON::Any.new(manufacturer_id.to_i64)
      record.as_h["printer_manufacturer"] = JSON.parse({
        "id"   => manufacturer_id,
        "name" => manufacturer_name,
      }.to_json)
    end

    if filament_size_id
      record.as_h["filament_size_id"] = JSON::Any.new(filament_size_id.to_i64)
      record.as_h["filament_size"] = JSON.parse({
        "id"   => filament_size_id,
        "name" => filament_size_name,
      }.to_json)
    end

    server.printer_model_records << record
  end

  # Replaces the fake server's models with *count* records shaped like the real
  # catalog response, with ids 1 through *count*.
  private def seed_real_models(server : Drar::Fake::Server, count : Int32) : Nil
    server.printer_model_records.clear
    count.times do |index|
      id = index + 1
      server.printer_model_records << JSON.parse({
        "id"                   => id,
        "name"                 => "Model #{id}",
        "x_size"               => 100,
        "y_size"               => 100,
        "z_size"               => 100,
        "printer_type"         => "FDM",
        "image_url"            => "https://example.test/model-#{id}.png",
        "filament_size"        => {"id" => 3, "size" => "1.75"},
        "printer_manufacturer" => {"id" => 1, "name" => "Prusa"},
      }.to_json)
    end
  end

  # Fills the model catalog with 250 generic models followed by a full target
  # model with id 251, placing the target on the third catalog page.
  private def add_target_model_on_the_third_catalog_page(server : Drar::Fake::Server) : Nil
    server.printer_model_records.clear
    (1..250).each do |i|
      server.printer_model_records << JSON.parse({
        "id"           => i,
        "name"         => "Model #{i}",
        "printer_type" => "FDM",
      }.to_json)
    end
    server.printer_model_records << JSON.parse({
      "id"                      => 251,
      "name"                    => "Target Model",
      "printer_type"            => "SLA",
      "x_size"                  => 310,
      "y_size"                  => 220,
      "z_size"                  => 330,
      "printer_manufacturer_id" => 2,
      "printer_manufacturer"    => {"id" => 2, "name" => "Elegoo"},
      "filament_size_id"        => 3,
      "filament_size"           => {"id" => 3, "name" => "2.85"},
      "image_url"               => "https://example.test/target-model.png",
    }.to_json)
  end

  # Replaces the fake server's printers with *count* working Prusa FDM
  # printers whose ids are 1 through *count*.
  private def seed_printer_pages(server : Drar::Fake::Server, count : Int32) : Nil
    server.printer_records.clear
    count.times do |index|
      id = index + 1
      server.printer_records << JSON.parse({
        "id"                   => id,
        "name"                 => "Printer #{id}",
        "status"               => "working",
        "printer_type"         => 0,
        "printer_manufacturer" => {"name" => "Prusa"},
      }.to_json)
    end
  end

  # Appends a printer with every field the local filters look at.
  private def add_detailed_printer(
    server : Drar::Fake::Server,
    id : Int,
    name : String,
    status : String,
    printer_type : Int,
    manufacturer : String,
  ) : Nil
    server.printer_records << JSON.parse({
      "id"                   => id,
      "name"                 => name,
      "status"               => status,
      "printer_type"         => printer_type,
      "printer_manufacturer" => {"name" => manufacturer},
    }.to_json)
  end

  # The query string of every call the fake server answered.
  private def queries(server : Drar::Fake::Server) : Array(String)
    server.calls.map { |call| call.query || "" }
  end

  # The query parameters of the last call the fake server answered.
  private def last_params(server : Drar::Fake::Server) : Hash(String, String)
    URI::Params.parse(server.calls.last.query || "").to_h
  end

  # The ids of a JSON list output, in the order they are listed.
  private def listed_ids(output : String) : Array(String)
    JSON.parse(output).as_a.map(&.["id"].as_s)
  end

  # How *ids* are ordered relative to each other in a JSON list output.
  private def relative_order(output : String, ids : Array(String)) : Array(String)
    listed_ids(output).select { |id| ids.includes?(id) }
  end

  def test_list_can_be_searched_case_insensitively
    with_server do |server|
      code, output, error = run_cli(["printers", "list", "--query=elegoo"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "Elegoo Mars"
      refute_includes output, "Workshop"
    end
  end

  def test_list_sorts_by_name
    with_server do |server|
      code, output, error = run_cli(["printers", "list", "--sort=name"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_ordered output, "Elegoo Mars", "Workshop"
      assert_equal ["page=1&per_page=30&sort=name"], queries(server)
    end
  end

  def test_search_and_short_alias_filter_like_query
    with_server do |server|
      _query_code, query_output, _query_error = run_cli(["printers", "list", "--query=elegoo"], api_env(server))
      code, search_output, error = run_cli(["printers", "list", "--search=elegoo"], api_env(server))
      short_code, short_output, short_error = run_cli(["printers", "list", "-S", "elegoo"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal 0, short_code
      assert_empty short_error
      assert_equal query_output, search_output
      assert_equal query_output, short_output
      assert_includes query_output, "Elegoo Mars"
      refute_includes query_output, "Workshop"
    end
  end

  def test_query_and_search_with_the_same_value_are_accepted
    with_server do |server|
      code, output, error = run_cli(
        ["printers", "list", "--query=Workshop", "--search=Workshop"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_includes output, "Workshop"
    end
  end

  def test_query_and_search_with_different_values_are_a_usage_error
    with_server do |server|
      code, output, error = run_cli(
        ["printers", "list", "--query=Workshop", "--search=Elegoo"],
        api_env(server),
      )

      assert_equal 2, code
      assert_empty output
      assert_includes error, "--query and --search are aliases; pass only one"
      assert_empty server.calls
    end
  end

  def test_sort_refuses_an_unknown_field
    with_server do |server|
      code, output, error = run_cli(["printers", "list", "--sort=nope"], api_env(server))

      assert_equal 2, code
      assert_empty output
      assert_includes error, %(--sort has no field "nope")
      assert_empty server.calls
    end
  end

  def test_sort_refuses_size
    with_server do |server|
      code, output, error = run_cli(["printers", "list", "--sort=size"], api_env(server))

      assert_equal 2, code
      assert_empty output
      assert_includes error, %(--sort has no field "size")
      assert_empty server.calls
    end
  end

  def test_sort_refuses_an_unknown_field_in_any_comma_separated_key
    ["nope", "name,nope"].each do |value|
      with_server do |server|
        code, output, error = run_cli(["printers", "list", "--sort=#{value}"], api_env(server))

        assert_equal 2, code, value
        assert_empty output, value
        assert_includes error, %(--sort has no field "nope"), value
        assert_includes error, "pick one of", value
        assert_empty server.calls, value
      end
    end
  end

  def test_sort_refuses_values_that_are_not_marten_syntax
    [
      "name desc",
      "name asc",
      "-name desc",
      "-name asc",
      "name sideways",
      "name id",
      "- name",
      "--name",
      "name,",
      ",name",
      "name,,id",
      "-",
    ].each do |value|
      with_server do |server|
        code, output, error = run_cli(["printers", "list", "--sort=#{value}"], api_env(server))

        assert_equal 2, code, value
        assert_empty output, value
        assert_equal(
          "drarctl: --sort must be FIELD or -FIELD, comma separated, not #{value.inspect}\n",
          error,
          value,
        )
        assert_empty server.calls, value
      end
    end
  end

  def test_manufacturers_sort_is_numeric_when_both_values_are_numbers
    with_server do |server|
      add_manufacturer(server, 30, "Ten")
      add_manufacturer(server, 4, "Two")

      code, output, error = run_cli(["printer-manufacturers", "list", "--format=json", "--sort=id"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal ["4", "30"], relative_order(output, ["4", "30"])
    end
  end

  def test_manufacturers_sort_ignores_case
    with_server do |server|
      add_manufacturer(server, 40, "apple")
      add_manufacturer(server, 41, "Zebra")

      code, output, error = run_cli(["printer-manufacturers", "list", "--format=json", "--sort=name"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal ["40", "41"], relative_order(output, ["40", "41"])
    end
  end

  def test_manufacturers_sort_keeps_the_original_order_of_ties_in_both_directions
    with_server do |server|
      add_manufacturer(server, 50, "Tie A")
      add_manufacturer(server, 51, "Tie A")
      add_manufacturer(server, 52, "Tie A")

      ["--sort=name", "--sort=-name"].each do |flag|
        code, output, error = run_cli(["printer-manufacturers", "list", "--format=json", flag], api_env(server))

        assert_equal 0, code
        assert_empty error
        assert_equal ["50", "51", "52"], relative_order(output, ["50", "51", "52"])
      end
    end
  end

  def test_manufacturers_sort_by_several_keys_left_to_right
    with_server do |server|
      server.printer_manufacturer_records.clear
      add_manufacturer(server, 1, "Alpha")
      add_manufacturer(server, 2, "Zulu")
      add_manufacturer(server, 3, "Alpha")

      code, output, error = run_cli(
        ["printer-manufacturers", "list", "--format=json", "--sort=name,-id"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal ["3", "1", "2"], relative_order(output, ["1", "2", "3"])

      code, output, error = run_cli(
        ["printer-manufacturers", "list", "--format=json", "--sort=name"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal ["1", "3", "2"], relative_order(output, ["1", "2", "3"])
    end
  end

  def test_manufacturers_sort_by_name_keeps_ties_in_their_original_order
    with_server do |server|
      server.printer_manufacturer_records.clear
      add_manufacturer(server, 1, "Beta")
      add_manufacturer(server, 3, "Alpha")
      add_manufacturer(server, 2, "Alpha")

      code, output, error = run_cli(
        ["printer-manufacturers", "list", "--format=json", "--sort=name"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal ["3", "2", "1"], relative_order(output, ["1", "2", "3"])
    end
  end

  def test_sort_validates_before_signing_in
    with_server do |server|
      code, output, error = run_cli(["printers", "list", "--sort=bogus"], signed_out_env(server))

      assert_equal 2, code
      assert_empty output
      assert_includes error, %(--sort has no field "bogus")
      assert_empty server.calls
    end
  end

  def test_sort_validates_before_an_empty_search_result
    with_server do |server|
      code, output, error = run_cli(["printers", "list", "--query=zzz", "--sort=bogus"], api_env(server))

      assert_equal 2, code
      assert_empty output
      assert_includes error, %(--sort has no field "bogus")
      assert_empty server.calls
    end
  end

  def test_sort_validates_before_web
    with_server do |server|
      code, output, error = run_cli(["printers", "list", "--web", "--sort=bogus"], api_env(server))

      assert_equal 2, code
      assert_empty output
      assert_includes error, %(--sort has no field "bogus")
      assert_empty server.calls
    end
  end

  def test_manufacturers_sort_compares_large_numbers_exactly
    with_server do |server|
      add_manufacturer(server, 9007199254740993, "Larger")
      add_manufacturer(server, 9007199254740992, "Smaller")

      {
        "--sort=id"  => ["9007199254740992", "9007199254740993"],
        "--sort=-id" => ["9007199254740993", "9007199254740992"],
      }.each do |flag, expected|
        code, output, error = run_cli(["printer-manufacturers", "list", "--format=json", flag], api_env(server))

        assert_equal 0, code, flag
        assert_empty error, flag
        assert_equal expected, relative_order(output, ["9007199254740992", "9007199254740993"]), flag
      end
    end
  end

  def test_manufacturers_equal_numbers_keep_their_original_order_in_both_directions
    with_server do |server|
      add_manufacturer(server, 60, "1")
      add_manufacturer(server, 61, "01")

      ["--sort=name", "--sort=-name"].each do |flag|
        code, output, error = run_cli(["printer-manufacturers", "list", "--format=json", flag], api_env(server))

        assert_equal 0, code
        assert_empty error
        # "1" and "01" are the same number, so the tie keeps the first one first.
        assert_equal ["60", "61"], relative_order(output, ["60", "61"])
      end
    end
  end

  def test_manufacturers_exponent_notation_sorts_as_text_without_crashing
    with_server do |server|
      add_manufacturer(server, 62, "1e999999999")

      code, output, error = run_cli(["printer-manufacturers", "list", "--sort=name"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "1e999999999"
    end
  end

  def test_manufacturers_numbers_sort_before_text_in_both_directions
    with_server do |server|
      add_manufacturer(server, 63, "9")
      add_manufacturer(server, 64, "abc")

      code, output, error = run_cli(["printer-manufacturers", "list", "--format=json", "--sort=name"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal ["63", "64"], relative_order(output, ["63", "64"])

      code, output, error = run_cli(["printer-manufacturers", "list", "--format=json", "--sort=-name"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal ["64", "63"], relative_order(output, ["63", "64"])
    end
  end

  def test_api_list_refuses_an_invalid_sort_value_before_the_request
    with_server do |server|
      code, output, error = run_cli(["requests", "list", "--sort=created_at sideways"], api_env(server))

      assert_equal 2, code
      assert_empty output
      assert_equal(
        "drarctl: --sort must be FIELD or -FIELD, comma separated, not \"created_at sideways\"\n",
        error,
      )
      assert_empty server.calls
    end
  end

  def test_local_list_refuses_an_invalid_sort_value
    with_server do |server|
      code, output, error = run_cli(["printer-manufacturers", "list", "--sort=name desc"], api_env(server))

      assert_equal 2, code
      assert_empty output
      assert_equal(
        "drarctl: --sort must be FIELD or -FIELD, comma separated, not \"name desc\"\n",
        error,
      )
      assert_empty server.calls
    end
  end

  def test_models_list_refuses_an_unknown_sort_field
    with_server do |server|
      code, output, error = run_cli(["printer-models", "list", "--sort=bogus"], api_env(server))

      assert_equal 2, code
      assert_empty output
      assert_includes error, %(--sort has no field "bogus")
      assert_empty server.calls
    end
  end

  def test_manufacturers_list_refuses_an_unknown_sort_field
    with_server do |server|
      code, output, error = run_cli(["printer-manufacturers", "list", "--sort=bogus"], api_env(server))

      assert_equal 2, code
      assert_empty output
      assert_includes error, %(--sort has no field "bogus")
      assert_empty server.calls
    end
  end

  def test_manufacturers_list_can_be_searched
    with_server do |server|
      code, output, error = run_cli(["printer-manufacturers", "list", "--query=eleg"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "Elegoo"
      refute_includes output, "Prusa"
    end
  end

  def test_manufacturers_list_sorts_by_name_descending
    with_server do |server|
      server.printer_manufacturer_records << JSON.parse(%({"id": 50, "name": "Zebra"}))

      code, output, error = run_cli(
        ["printer-manufacturers", "list", "--format=json", "--sort=-name"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      # Zebra was appended last, so only a real descending sort puts it first.
      assert_equal ["50", "1", "2"], relative_order(output, ["50", "1", "2"])
    end
  end

  def test_models_list_can_be_searched_and_says_when_nothing_matches
    with_server do |server|
      code, output, error = run_cli(["printer-models", "list", "--query=mk4"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "MK4"
      assert_equal "mk4", last_params(server)["q"]?

      code, output, error = run_cli(["printer-models", "list", "--query=nope"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 0 of 0 printer-models\nNo records.\n", output
      assert_equal "nope", last_params(server)["q"]?
    end
  end

  def test_create_without_a_name_or_model_is_a_usage_error
    assert_create_usage_exactly(create_args_without("name"), "printers create needs --name")
  end

  def test_update_without_status_is_a_usage_error
    with_server do |server|
      code, output, error = run_cli(["printers", "update", "7"], api_env(server))

      assert_equal 2, code
      assert_empty output
      assert_equal "drarctl: printers update needs --status\n", error
      assert_empty server.calls
    end
  end
end
