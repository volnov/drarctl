require "http/server"
require "json"
require "minitest/autorun"
require "socket"

require "../../cli"
require "../test_helper"

# :nodoc:
class CLICommandsPrintersTest < Minitest::Test
  include Drar::CLI::TestHelper

  def no_env : Hash(String, String)
    Hash(String, String).new
  end

  def login_args : Array(String)
    ["auth", "login", "--client-id=#{Drar::Fake::Server::CLIENT_ID}"]
  end

  # An in-process server answering every request with *body*, for the
  # non-array response the fake printer endpoint cannot produce.
  private def with_json_stub(body : String, &)
    server = HTTP::Server.new do |context|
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

  def test_list_makes_one_call_with_no_query
    with_server do |server|
      code, _output, error = run_cli(["printers", "list"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal 1, server.calls.size
      assert_equal Drar::Client::USER_PRINTERS_PATH, server.calls.last.path
      assert_nil server.calls.last.query
    end
  end

  def test_list_help_has_no_page_flags
    code, output, error = run_cli(["printers", "list", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    refute_includes output, "--page"
    refute_includes output, "--per-page"
  end

  def test_list_refuses_page_flags
    with_server do |server|
      {"--page=2", "--per-page=2"}.each do |flag|
        code, output, error = run_cli(["printers", "list", flag], api_env(server))

        assert_equal 2, code
        assert_empty output
        assert_includes error, flag.split('=').first
      end
      assert_empty server.calls
    end
  end

  def test_list_help_lists_web
    code, output, error = run_cli(["printers", "list", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "--web"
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

  def test_client_printers_returns_the_array
    Drar::Fake::Server.run do |server|
      printers = server.client.printers

      assert_equal 2, printers.size
      assert_equal 7, printers.first["id"].as_i
      assert_equal "Prusa MK4", printers.first["name"].as_s
      assert_equal Drar::Client::USER_PRINTERS_PATH, server.calls.last.path
    end
  end

  def test_client_printers_refuses_a_body_that_is_not_an_array
    with_json_stub(%({"printers":[]})) do |url|
      client = Drar::Client.new(url, Drar::Session.new(access_token: "some-token"))

      error = assert_raises(Drar::Error) { client.printers }

      assert_match "no printer list", error.message.to_s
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

  def test_create_sends_a_post_with_the_provided_fields
    with_server do |server|
      code, _output, error = run_cli(["printers", "create", "--name=Foo", "--printer-type=FDM", "--x-size=100"], api_env(server))

      assert_equal 0, code
      assert_empty error

      call = server.calls.last
      assert_equal "POST", call.method
      assert_equal Drar::Client::USER_PRINTERS_PATH, call.path

      body = JSON.parse(call.body.not_nil!)
      assert_equal "Foo", body["name"].as_s
      assert_equal "FDM", body["printer_type"].as_s
      assert_equal 100, body["x_size"].as_i
    end
  end

  def test_update_sends_a_put_with_only_the_provided_fields
    with_server do |server|
      code, _output, error = run_cli(["printers", "update", "7", "--custom-name=Bar"], api_env(server))

      assert_equal 0, code
      assert_empty error

      call = server.calls.last
      assert_equal "PUT", call.method
      assert_equal "#{Drar::Client::USER_PRINTERS_PATH}/7", call.path

      body = JSON.parse(call.body.not_nil!)
      assert_equal "Bar", body["custom_name"].as_s
      refute body.as_h.has_key?("name")
    end
  end

  def test_status_sends_a_put_to_the_status_endpoint
    with_server do |server|
      code, _output, error = run_cli(["printers", "status", "7", "broken"], api_env(server))

      assert_equal 0, code
      assert_empty error

      call = server.calls.last
      assert_equal "PUT", call.method
      assert_equal "#{Drar::Client::USER_PRINTERS_PATH}/status/7", call.path

      body = JSON.parse(call.body.not_nil!)
      assert_equal "broken", body["status"].as_s
    end
  end

  def test_update_with_status_calls_the_status_endpoint
    with_server do |server|
      code, _output, error = run_cli(["printers", "update", "7", "--status=updating"], api_env(server))

      assert_equal 0, code
      assert_empty error

      call = server.calls.last
      assert_equal "PUT", call.method
      assert_equal "#{Drar::Client::USER_PRINTERS_PATH}/status/7", call.path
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
      code, output, error = run_cli(["printer-models", "list", "--manufacturer-id=1"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 1 of 1 printer-models", output.lines.first
      assert_includes output, "MK4"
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

  def test_create_without_a_name_is_a_usage_error
    with_server do |server|
      code, output, error = run_cli(["printers", "create"], api_env(server))

      assert_equal 2, code
      assert_empty output
      assert_match "printers create needs --name", error
      assert_empty server.calls
    end
  end

  def test_update_without_fields_is_a_usage_error
    with_server do |server|
      code, output, error = run_cli(["printers", "update", "7"], api_env(server))

      assert_equal 2, code
      assert_empty output
      assert_match "printers update needs at least one field", error
      assert_empty server.calls
    end
  end
end
