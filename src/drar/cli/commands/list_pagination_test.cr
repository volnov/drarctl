require "http/server"
require "json"
require "minitest/autorun"
require "socket"
require "uri"

require "../../cli"
require "../test_helper"

# :nodoc:
class CLICommandsListPaginationTest < Minitest::Test
  include Drar::CLI::TestHelper

  API_RESOURCES = ["requests", "fulfillment-requests", "fulfillment-reports", "printers"]

  def no_env : Hash(String, String)
    Hash(String, String).new
  end

  # Fills *server*'s list endpoint for *resource* with *count* records whose
  # ids are 1 through *count*, in order.
  private def seed(server : Drar::Fake::Server, resource : String, count : Int32) : Nil
    case resource
    when "requests"
      server.request_records.clear
      count.times do |index|
        id = index + 1
        server.request_records << JSON.parse(%({"id": #{id}, "product": {"name_uk": "Product #{id}"}}))
      end
    when "fulfillment-requests"
      server.fulfillment_request_records.clear
      count.times do |index|
        id = index + 1
        server.fulfillment_request_records << JSON.parse(%({"id": #{id}, "state": "approved", "request": {"id": #{id}, "product": {"name_uk": "Product #{id}"}}}))
      end
    when "fulfillment-reports"
      server.fulfillment_report_records.clear
      count.times do |index|
        id = index + 1
        server.fulfillment_report_records << JSON.parse(%({"id": #{id}, "request": {"id": #{id}}, "ttn": "TTN-#{id}"}))
      end
    when "printers"
      server.printer_records.clear
      count.times do |index|
        id = index + 1
        server.printer_records << JSON.parse(%({"id": #{id}, "name": "Printer #{id}", "status": "working"}))
      end
    when "printer-models"
      server.printer_model_records.clear
      count.times do |index|
        id = index + 1
        server.printer_model_records << JSON.parse(%({"id": #{id}, "name": "Model #{id}", "printer_type": "FDM"}))
      end
    when "printer-manufacturers"
      server.printer_manufacturer_records.clear
      count.times do |index|
        id = index + 1
        server.printer_manufacturer_records << JSON.parse(%({"id": #{id}, "name": "Manufacturer #{id}"}))
      end
    else
      raise ArgumentError.new("unknown resource for seeding: #{resource}")
    end
  end

  # Replaces the fake server's models with *count* records, alternating FDM and
  # SLA, whose names descend as their ids ascend so a name sort differs from
  # the id order.
  private def seed_typed_models(server : Drar::Fake::Server, count : Int32) : Nil
    server.printer_model_records.clear
    count.times do |index|
      id = index + 1
      server.printer_model_records << JSON.parse({
        "id"           => id,
        "name"         => "Model #{count - id}",
        "printer_type" => id.odd? ? "FDM" : "SLA",
      }.to_json)
    end
  end

  # The FDM model names of the fake server, in name order.
  private def sorted_fdm_names(server : Drar::Fake::Server) : Array(String)
    server.printer_model_records
      .select { |record| record["printer_type"]?.try(&.as_s?) == "FDM" }
      .map(&.["name"].as_s)
      .sort!
  end

  # The query string of every call the server answered.
  private def queries(server : Drar::Fake::Server) : Array(String)
    server.calls.map { |call| call.query || "" }
  end

  # The query parameters of the last call the server answered.
  private def last_params(server : Drar::Fake::Server) : Hash(String, String)
    URI::Params.parse(server.calls.last.query || "").to_h
  end

  # The ids of a JSON list output, in order.
  private def ids(output : String) : Array(String)
    JSON.parse(output).as_a.map(&.["id"].as_s)
  end

  # Appends a working FDM printer made by Prusa with the fields the local
  # filters read.
  private def add_printer(server : Drar::Fake::Server, id : Int, name : String) : Nil
    server.printer_records << JSON.parse({
      "id"                   => id,
      "name"                 => name,
      "custom_name"          => "",
      "x_size"               => 200,
      "y_size"               => 200,
      "z_size"               => 200,
      "printer_type"         => 0,
      "status"               => "working",
      "printer_model"        => {"name" => "Model"},
      "printer_manufacturer" => {"name" => "Prusa"},
    }.to_json)
  end

  # A working printer with *id* and the FDM (0) or SLA (1) *type*.
  private def typed_printer(id : Int32, type : Int32) : JSON::Any
    JSON.parse({
      "id"           => id,
      "name"         => "Printer #{id}",
      "status"       => "working",
      "printer_type" => type,
    }.to_json)
  end

  # Replaces the fake server's printers with *count* working printers whose ids
  # are 1 through *count* and whose types alternate FDM (odd ids) and SLA.
  private def seed_typed_printers(server : Drar::Fake::Server, count : Int32) : Nil
    server.printer_records.clear
    count.times do |index|
      id = index + 1
      server.printer_records << typed_printer(id, id.odd? ? 0 : 1)
    end
  end

  # Serves *pages* for the printers list in order, reporting the totals of the
  # whole list. With *filter* each page's results are narrowed by the requested
  # `printer_type` while the totals stay unfiltered, like an API that filters
  # its rows but not its count. Yields the API URL and the queries received.
  private def with_printer_pages(
    pages : Array(Array(JSON::Any)),
    *,
    filter : Bool = false,
    &
  ) : Nil
    received = [] of String
    mutex = Mutex.new
    total_count = pages.sum(&.size)

    server = HTTP::Server.new do |context|
      request = context.request
      context.response.content_type = "application/json"

      if request.path == Drar::Client::USER_PRINTERS_PATH
        params = URI::Params.parse(request.query || "")
        page = params["page"]?.try(&.to_i?) || 1
        mutex.synchronize { received << (request.query || "") }
        results = pages[page - 1]? || [] of JSON::Any
        if filter && (wanted = params["printer_type"]?)
          results = results.select { |record| printer_type_matches?(record, wanted) }
        end

        context.response.print({
          "total_pages" => pages.size,
          "total_count" => total_count,
          "results"     => results,
        }.to_json)
      else
        context.response.print({"results" => [] of JSON::Any, "total_pages" => 0, "total_count" => 0}.to_json)
      end
    end

    address = server.bind_tcp("127.0.0.1", 0)
    spawn { server.listen unless server.closed? }

    begin
      yield "http://#{address.address}:#{address.port}", received
    ensure
      server.close
    end
  end

  # Whether *record* carries the printer type *wanted* names, as a name in any
  # case or as the numeric id.
  private def printer_type_matches?(record : JSON::Any, wanted : String) : Bool
    value = record["printer_type"]?
    return false unless value

    id = value.as_i?
    actual = value.as_s? || id.try { |number| Drar::Dictionary.printer_type_name(number) }
    actual.try(&.upcase) == wanted.upcase
  end

  # Runs the default invocation of *resource* against 35 records and checks
  # that it reads only the first 30, in JSON and text.
  private def assert_default_api_limit(resource : String) : Nil
    with_server do |server|
      seed(server, resource, 35)

      code, output, error = run_cli([resource, "list", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal (1..30).map(&.to_s), ids(output)
      assert_equal ["page=1&per_page=30"], queries(server)

      server.calls.clear
      code, output, error = run_cli([resource, "list"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 30 of 35 #{resource}", output.lines.first
      assert_equal ["page=1&per_page=30"], queries(server)
    end
  end

  # Checks the page-size cap *max*: exactly the cap is one request, and one
  # record over it reads a second page of the full page size.
  private def assert_api_page_cap(resource : String, max : Int32, total : Int32) : Nil
    with_server do |server|
      seed(server, resource, total)

      code, output, error = run_cli([resource, "list", "--limit=#{max}", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal (1..max).map(&.to_s), ids(output)
      assert_equal ["page=1&per_page=#{max}"], queries(server)

      server.calls.clear
      code, output, error = run_cli([resource, "list", "--limit=#{max + 1}", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal (1..(max + 1)).map(&.to_s), ids(output)
      assert_equal [
        "page=1&per_page=#{max}",
        "page=2&per_page=#{max}",
      ], queries(server)

      server.calls.clear
      code, output, error = run_cli([resource, "list", "--limit=#{max + 1}"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing #{max + 1} of #{total} #{resource}", output.lines.first
      assert_equal [
        "page=1&per_page=#{max}",
        "page=2&per_page=#{max}",
      ], queries(server)
    end
  end

  # Checks that `--per-page` above the cap *max* is rejected as an unknown flag
  # instead of aliasing `--limit`, without reading the API.
  private def assert_per_page_rejected(resource : String, max : Int32, total : Int32) : Nil
    with_server do |server|
      seed(server, resource, total)

      code, output, error = run_cli(
        [resource, "list", "--per-page=#{max + 1}", "--format=json"],
        api_env(server),
      )

      assert_equal 2, code
      assert_empty output
      assert_includes error, "unknown flag --per-page"
      assert_empty server.calls
    end
  end

  # Serves *body* for every request, for response shapes the fake list
  # endpoint does not produce.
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

  # Serves a fulfillment-requests list whose first page is full and whose
  # second page is *second_page*, while always claiming five pages / 500
  # records. Yields the API URL and the list queries received.
  private def with_short_list_stub(second_page : Array(JSON::Any), &)
    first_page = (1..100).map { |id| JSON.parse({"id" => id}.to_json) }
    received = [] of String
    mutex = Mutex.new

    server = HTTP::Server.new do |context|
      request = context.request
      context.response.content_type = "application/json"

      if request.path == Drar::Client::FULFILLMENT_REQUESTS_PATH
        params = URI::Params.parse(request.query || "")
        page = params["page"]?.try(&.to_i?) || 1
        query = request.query || ""
        mutex.synchronize { received << query }

        results = case page
                  when 1 then first_page
                  when 2 then second_page
                  else        [] of JSON::Any
                  end

        context.response.print({
          "total_pages" => 5,
          "total_count" => 500,
          "results"     => results,
        }.to_json)
      else
        context.response.print({"results" => [] of JSON::Any, "total_pages" => 0, "total_count" => 0}.to_json)
      end
    end

    address = server.bind_tcp("127.0.0.1", 0)
    spawn { server.listen unless server.closed? }

    begin
      yield "http://#{address.address}:#{address.port}", received
    ensure
      server.close
    end
  end

  def test_requests_defaults_to_the_first_30_records
    assert_default_api_limit("requests")
  end

  def test_fulfillment_requests_defaults_to_the_first_30_records
    assert_default_api_limit("fulfillment-requests")
  end

  def test_fulfillment_reports_defaults_to_the_first_30_records
    assert_default_api_limit("fulfillment-reports")
  end

  def test_printers_defaults_to_the_first_30_records
    assert_default_api_limit("printers")
  end

  def test_printer_models_defaults_to_the_first_30_records
    with_server do |server|
      seed(server, "printer-models", 35)

      code, output, error = run_cli(["printer-models", "list", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal (1..30).map(&.to_s), ids(output)
      assert_equal ["limit=30"], queries(server)

      server.calls.clear
      code, output, error = run_cli(["printer-models", "list"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 30 of 35 printer-models", output.lines.first
      assert_equal ["limit=30"], queries(server)
    end
  end

  def test_printer_manufacturers_defaults_to_the_first_30_records
    with_server do |server|
      seed(server, "printer-manufacturers", 35)

      code, output, error = run_cli(["printer-manufacturers", "list", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal (1..30).map(&.to_s), ids(output)

      code, output, error = run_cli(["printer-manufacturers", "list"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 30 of 35 printer-manufacturers", output.lines.first
    end
  end

  def test_printers_limit_truncates_to_the_requested_count_but_summarizes_the_total
    with_server do |server|
      seed(server, "printers", 35)

      code, output, error = run_cli(["printers", "list", "--limit=5", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal (1..5).map(&.to_s), ids(output)
      assert_equal ["page=1&per_page=5"], queries(server)

      server.calls.clear
      code, output, error = run_cli(["printers", "list", "--limit=5"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 5 of 35 printers", output.lines.first
      assert_equal ["page=1&per_page=5"], queries(server)
    end
  end

  def test_printers_limit_above_the_total_shows_every_printer
    with_server do |server|
      seed(server, "printers", 35)

      code, output, error = run_cli(["printers", "list", "--limit=100", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal (1..35).map(&.to_s), ids(output)
      assert_equal ["page=1&per_page=100"], queries(server)

      server.calls.clear
      code, output, error = run_cli(["printers", "list", "--limit=100"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 35 of 35 printers", output.lines.first
      assert_equal ["page=1&per_page=100"], queries(server)
    end
  end

  def test_printers_reject_invalid_limits_before_reading_the_api
    {"0", "-1", "abc"}.each do |value|
      with_server do |server|
        code, output, error = run_cli(["printers", "list", "--limit=#{value}"], api_env(server))

        assert_equal 2, code
        assert_empty output
        assert_includes error, "--limit needs a positive number"
        assert_empty server.calls
      end
    end
  end

  def test_printers_reject_the_page_flag_before_reading_the_api
    ["--page=2", "--page=", "--page"].each do |flag|
      with_server do |server|
        code, output, error = run_cli(["printers", "list", flag], api_env(server))

        assert_equal 2, code
        assert_empty output
        assert_includes error, "unknown flag --page"
        assert_empty server.calls
      end
    end
  end

  def test_explicit_limit_renders_one_page_when_it_fits
    API_RESOURCES.each do |resource|
      with_server do |server|
        seed(server, resource, 12)

        code, output, error = run_cli([resource, "list", "--limit=5", "--format=json"], api_env(server))

        assert_equal 0, code
        assert_empty error
        assert_equal (1..5).map(&.to_s), ids(output)
        assert_equal ["page=1&per_page=5"], queries(server)
      end
    end
  end

  def test_page_flag_is_rejected_for_every_api_list
    API_RESOURCES.each do |resource|
      with_server do |server|
        seed(server, resource, 12)

        code, output, error = run_cli(
          [resource, "list", "--page=2", "--limit=5", "--format=json"],
          api_env(server),
        )

        assert_equal 2, code
        assert_empty output
        assert_includes error, "unknown flag --page"
        assert_empty server.calls
      end
    end
  end

  def test_requests_cap_is_50_and_one_over_it_paginates
    assert_api_page_cap("requests", 50, 75)
  end

  def test_fulfillment_requests_cap_is_100_and_one_over_it_paginates
    assert_api_page_cap("fulfillment-requests", 100, 150)
  end

  def test_fulfillment_reports_cap_is_100_and_one_over_it_paginates
    assert_api_page_cap("fulfillment-reports", 100, 150)
  end

  def test_printers_cap_is_100_and_one_over_it_paginates
    assert_api_page_cap("printers", 100, 150)
  end

  def test_requests_per_page_is_rejected_as_an_unknown_flag
    assert_per_page_rejected("requests", 50, 75)
  end

  def test_fulfillment_requests_per_page_is_rejected_as_an_unknown_flag
    assert_per_page_rejected("fulfillment-requests", 100, 150)
  end

  def test_fulfillment_reports_per_page_is_rejected_as_an_unknown_flag
    assert_per_page_rejected("fulfillment-reports", 100, 150)
  end

  def test_printers_per_page_is_rejected_as_an_unknown_flag
    assert_per_page_rejected("printers", 100, 150)
  end

  def test_printers_huge_limit_stops_once_the_available_records_are_exhausted
    with_server do |server|
      seed(server, "printers", 230)
      expected_queries = [
        "page=1&per_page=100",
        "page=2&per_page=100",
        "page=3&per_page=100",
      ]

      code, output, error = run_cli(
        ["printers", "list", "--limit=1000000", "--format=json"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal (1..230).map(&.to_s), ids(output)
      assert_equal expected_queries, queries(server)

      server.calls.clear
      code, output, error = run_cli(["printers", "list", "--limit=1000000"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 230 of 230 printers", output.lines.first
      assert_equal expected_queries, queries(server)
    end
  end

  def test_printers_limit_on_an_exact_page_multiple_stops_without_another_request
    with_server do |server|
      seed(server, "printers", 200)
      expected_queries = [
        "page=1&per_page=100",
        "page=2&per_page=100",
      ]

      code, output, error = run_cli(
        ["printers", "list", "--limit=1000", "--format=json"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal (1..200).map(&.to_s), ids(output)
      assert_equal expected_queries, queries(server)

      server.calls.clear
      code, output, error = run_cli(["printers", "list", "--limit=1000"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 200 of 200 printers", output.lines.first
      assert_equal expected_queries, queries(server)
    end
  end

  def test_printers_type_filter_reads_every_filtered_page_before_the_limit
    with_server do |server|
      seed_typed_printers(server, 250)
      expected_queries = [
        "page=1&per_page=100&printer_type=SLA",
        "page=2&per_page=100&printer_type=SLA",
      ]

      code, output, error = run_cli(
        ["printers", "list", "--type=SLA", "--limit=1", "--format=json"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      parsed = JSON.parse(output).as_a
      assert_equal 1, parsed.size
      assert_equal "SLA", parsed.first["type"].as_s
      assert_equal expected_queries, queries(server)

      server.calls.clear
      code, output, error = run_cli(
        ["printers", "list", "--type=SLA", "--limit=1"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 1 of 125 printers", output.lines.first
      assert_equal expected_queries, queries(server)
    end
  end

  def test_printers_type_filter_keeps_scanning_when_the_api_ignores_it
    first_page = (1..100).map { |id| typed_printer(id, 0) }
    second_page = [typed_printer(101, 1)]
    expected_queries = [
      "page=1&per_page=100&printer_type=SLA",
      "page=2&per_page=100&printer_type=SLA",
    ]

    with_printer_pages([first_page, second_page]) do |url, received|
      env = {"DRAR_API_URL" => url, "DRAR_ACCESS_TOKEN" => "test-token"}

      code, output, error = run_cli(
        ["printers", "list", "--type=SLA", "--format=json"],
        env,
      )

      assert_equal 0, code
      assert_empty error
      assert_equal ["101"], ids(output)
      assert_equal expected_queries, received
    end
  end

  def test_printers_type_filter_terminates_when_the_api_filters_rows_but_not_counts
    pages = [
      (1..100).map { |id| typed_printer(id, 1) },
      (101..200).map { |id| typed_printer(id, 1) },
      (201..250).map { |id| typed_printer(id, 0) },
    ]
    expected_queries = [
      "page=1&per_page=100&printer_type=SLA",
      "page=2&per_page=100&printer_type=SLA",
      "page=3&per_page=100&printer_type=SLA",
    ]

    with_printer_pages(pages, filter: true) do |url, received|
      env = {"DRAR_API_URL" => url, "DRAR_ACCESS_TOKEN" => "test-token"}

      code, output, error = run_cli(
        ["printers", "list", "--type=SLA", "--limit=1000", "--format=json"],
        env,
      )

      assert_equal 0, code
      assert_empty error
      parsed = JSON.parse(output).as_a
      assert_equal 200, parsed.size
      assert_equal ["SLA"], parsed.map(&.["type"].as_s).uniq!
      assert_equal expected_queries, received
    end
  end

  def test_printer_models_reject_invalid_limits_before_reading_the_api
    {"0", "-1", "abc"}.each do |value|
      with_server do |server|
        code, output, error = run_cli(["printer-models", "list", "--limit=#{value}"], api_env(server))

        assert_equal 2, code
        assert_empty output
        assert_includes error, "--limit needs a positive number"
        assert_empty server.calls
      end
    end
  end

  def test_printer_manufacturers_reject_invalid_limits_before_reading_the_api
    {"0", "-1", "abc"}.each do |value|
      with_server do |server|
        code, output, error = run_cli(
          ["printer-manufacturers", "list", "--limit=#{value}"],
          api_env(server),
        )

        assert_equal 2, code
        assert_empty output
        assert_includes error, "--limit needs a positive number"
        assert_empty server.calls
      end
    end
  end

  def test_printer_models_accepts_a_valid_limit
    with_server do |server|
      code, output, error = run_cli(
        ["printer-models", "list", "--limit=1", "--format=json"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      parsed = JSON.parse(output).as_a
      assert_equal 1, parsed.size
      assert_equal "10", parsed[0]["id"].as_s
      assert_equal "MK4", parsed[0]["name"].as_s
      assert_equal "FDM", parsed[0]["type"].as_s
      assert_equal "250x210x220", parsed[0]["size"].as_s
      assert_equal "limit=1", queries(server).last

      server.calls.clear
      code, output, error = run_cli(
        ["printer-models", "list", "--limit=1"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 1 of 1 printer-models", output.lines.first
      assert_equal "limit=1", queries(server).last
    end
  end

  def test_printer_manufacturers_summary_uses_the_filtered_count
    with_server do |server|
      code, output, error = run_cli(["printer-manufacturers", "list", "--query=eleg"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 1 of 1 printer-manufacturers", output.lines.first
    end
  end

  def test_printer_manufacturers_json_query_returns_only_the_match
    with_server do |server|
      code, output, error = run_cli(
        ["printer-manufacturers", "list", "--format=json", "--query=eleg"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      parsed = JSON.parse(output).as_a
      assert_equal 1, parsed.size
      assert_equal "Elegoo", parsed.first["name"].as_s
    end
  end

  def test_printer_manufacturers_summary_counts_filtered_matches_before_the_limit
    with_server do |server|
      server.printer_manufacturer_records << JSON.parse(%({"id": 3, "name": "Prusa Mini"}))
      server.printer_manufacturer_records << JSON.parse(%({"id": 4, "name": "Prusa XL"}))

      code, output, error = run_cli(
        ["printer-manufacturers", "list", "--query=prusa", "--limit=1"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 1 of 3 printer-manufacturers", output.lines.first

      code, output, error = run_cli(
        ["printer-manufacturers", "list", "--query=prusa", "--limit=1", "--format=json"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      parsed = JSON.parse(output).as_a
      assert_equal 1, parsed.size
      assert_equal "Prusa", parsed.first["name"].as_s
    end
  end

  def test_printer_models_type_filter_summarizes_the_filtered_matches
    with_server do |server|
      server.printer_model_records.clear
      server.printer_model_records << JSON.parse(%({"id": 10, "name": "MK4", "printer_type": "FDM"}))
      server.printer_model_records << JSON.parse(%({"id": 11, "name": "MK3", "printer_type": "FDM"}))
      server.printer_model_records << JSON.parse(%({"id": 12, "name": "Mars", "printer_type": "SLA"}))

      code, output, error = run_cli(["printer-models", "list", "--type=FDM"], api_env(server))

      assert_equal 0, code
      assert_empty error
      # The API filter counts its matches, not the endpoint's three records.
      assert_equal "Showing 2 of 2 printer-models", output.lines.first
      assert_equal "0", last_params(server)["type"]?
      refute_includes output, "Mars"

      code, output, error = run_cli(
        ["printer-models", "list", "--type=FDM", "--format=json"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal %w[10 11], ids(output)
    end
  end

  def test_printer_models_sends_the_numeric_type_filter
    with_server do |server|
      server.printer_model_records.clear
      server.printer_model_records << JSON.parse(%({"id": 1, "name": "Resin", "printer_type": "SLA"}))
      server.printer_model_records << JSON.parse(%({"id": 2, "name": "Filament", "printer_type": "FDM"}))

      {"SLA" => {"1", "1"}, "FDM" => {"0", "2"}}.each do |type, expected|
        sent, id = expected
        server.calls.clear

        code, output, error = run_cli(
          ["printer-models", "list", "--type=#{type}", "--limit=100", "--format=json"],
          api_env(server),
        )

        assert_equal 0, code
        assert_empty error
        assert_equal [id], ids(output)
        params = last_params(server)
        assert_equal "100", params["limit"]?
        assert_equal sent, params["type"]?
      end

      server.calls.clear
      code, output, error = run_cli(["printer-models", "list", "--type=SLA"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 1 of 1 printer-models", output.lines.first
      refute_includes output, "Filament"
    end
  end

  def test_printer_models_without_filters_sends_no_type_parameters
    with_server do |server|
      seed(server, "printer-models", 3)

      code, _output, error = run_cli(["printer-models", "list", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal ["limit=30"], queries(server)
      params = last_params(server)
      refute params.has_key?("type")
    end
  end

  def test_printer_models_query_summary_uses_the_envelope_total
    with_server do |server|
      server.printer_model_records.clear
      server.printer_model_records << JSON.parse(%({"id": 10, "name": "MK4", "printer_type": "FDM"}))
      server.printer_model_records << JSON.parse(%({"id": 11, "name": "MK3", "printer_type": "FDM"}))
      server.printer_model_records << JSON.parse(%({"id": 12, "name": "Mars", "printer_type": "SLA"}))

      code, output, error = run_cli(
        ["printer-models", "list", "--query=mk", "--limit=1"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 1 of 2 printer-models", output.lines.first

      code, output, error = run_cli(
        ["printer-models", "list", "--query=mk", "--limit=1", "--format=json"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal %w[10], ids(output)
    end
  end

  def test_printers_summary_counts_filtered_matches_before_the_limit
    with_server do |server|
      add_printer(server, 101, "Clone Printer 1")
      add_printer(server, 102, "Clone Printer 2")

      {
        "--query=clone"        => {"2", "101"},
        "--status=working"     => {"3", "7"},
        "--type=FDM"           => {"3", "7"},
        "--manufacturer=Prusa" => {"3", "7"},
      }.each do |filter, expected|
        total, first_id = expected

        code, output, error = run_cli(
          ["printers", "list", filter, "--limit=1"],
          api_env(server),
        )

        assert_equal 0, code
        assert_empty error
        assert_equal "Showing 1 of #{total} printers", output.lines.first

        code, output, error = run_cli(
          ["printers", "list", filter, "--limit=1", "--format=json"],
          api_env(server),
        )

        assert_equal 0, code
        assert_empty error
        parsed = JSON.parse(output).as_a
        assert_equal 1, parsed.size
        assert_equal first_id, parsed.first["id"].as_s
      end
    end
  end

  def test_printers_forward_the_sort_and_read_one_page
    with_server do |server|
      server.printer_records.clear
      add_printer(server, 1, "Charlie")
      add_printer(server, 2, "Alpha")
      add_printer(server, 3, "Bravo")

      {
        "--sort=name"  => {"Alpha", "name"},
        "--sort=-name" => {"Charlie", "-name"},
      }.each do |sort, expected|
        expected_name, sent = expected
        server.calls.clear

        code, output, error = run_cli(["printers", "list", sort, "--limit=1"], api_env(server))

        assert_equal 0, code
        assert_empty error
        assert_equal "Showing 1 of 3 printers", output.lines.first
        assert_includes output, expected_name
        assert_equal ["page=1&per_page=1&sort=#{sent}"], queries(server)

        server.calls.clear
        code, output, error = run_cli(["printers", "list", sort, "--limit=1", "--format=json"], api_env(server))

        assert_equal 0, code
        assert_empty error
        parsed = JSON.parse(output).as_a
        assert_equal 1, parsed.size
        assert_equal expected_name, parsed.first["name"].as_s
        assert_equal ["page=1&per_page=1&sort=#{sent}"], queries(server)
      end
    end
  end

  def test_printer_models_sort_before_applying_the_limit
    with_server do |server|
      server.printer_model_records.clear
      server.printer_model_records << JSON.parse(%({"id": 1, "name": "Charlie", "printer_type": "FDM"}))
      server.printer_model_records << JSON.parse(%({"id": 2, "name": "Alpha", "printer_type": "FDM"}))
      server.printer_model_records << JSON.parse(%({"id": 3, "name": "Bravo", "printer_type": "FDM"}))

      {"--sort=name" => {"Alpha", "name"}, "--sort=-name" => {"Charlie", "-name"}}.each do |sort, expected|
        expected_name, sent = expected
        server.calls.clear
        code, output, error = run_cli(["printer-models", "list", sort, "--limit=1"], api_env(server))

        assert_equal 0, code
        assert_empty error
        assert_equal "Showing 1 of 3 printer-models", output.lines.first
        assert_includes output, expected_name
        assert_equal "1", last_params(server)["limit"]?
        assert_equal sent, last_params(server)["sort"]?

        server.calls.clear
        code, output, error = run_cli(["printer-models", "list", sort, "--limit=1", "--format=json"], api_env(server))

        assert_equal 0, code
        assert_empty error
        parsed = JSON.parse(output).as_a
        assert_equal 1, parsed.size
        assert_equal expected_name, parsed.first["name"].as_s
      end
    end
  end

  def test_printer_models_forwards_since_on_the_first_request
    with_server do |server|
      seed(server, "printer-models", 10)

      code, output, error = run_cli(["printer-models", "list", "--since=5", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal (6..10).map(&.to_s), ids(output)
      assert_equal "5", last_params(server)["since"]?
      assert_equal "30", last_params(server)["limit"]?
    end
  end

  def test_printer_models_accepts_since_zero
    with_server do |server|
      seed(server, "printer-models", 3)

      code, output, error = run_cli(["printer-models", "list", "--since=0", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal %w[1 2 3], ids(output)
      # Zero is the default anchor: either omitted or sent as zero.
      assert_includes [nil, "0"], last_params(server)["since"]?
    end
  end

  def test_printer_models_paginates_with_the_since_cursor
    with_server do |server|
      seed(server, "printer-models", 250)

      code, output, error = run_cli(["printer-models", "list", "--limit=120", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal (1..120).map(&.to_s), ids(output)
      assert_equal [
        {"limit" => "100"},
        {"limit" => "20", "since" => "100"},
      ], server.calls.map { |call| URI::Params.parse(call.query || "").to_h }
    end
  end

  def test_printer_models_uses_the_remaining_count_on_the_last_cursor_page
    with_server do |server|
      seed(server, "printer-models", 300)

      code, output, error = run_cli(["printer-models", "list", "--limit=250", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal (1..250).map(&.to_s), ids(output)
      assert_equal [
        {"limit" => "100"},
        {"limit" => "100", "since" => "100"},
        {"limit" => "50", "since" => "200"},
      ], server.calls.map { |call| URI::Params.parse(call.query || "").to_h }

      server.calls.clear
      code, output, error = run_cli(["printer-models", "list", "--limit=250"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 250 of 300 printer-models", output.lines.first
    end
  end

  def test_printer_models_stops_when_the_records_are_exhausted
    with_server do |server|
      seed(server, "printer-models", 150)

      code, output, error = run_cli(["printer-models", "list", "--limit=1000", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal (1..150).map(&.to_s), ids(output)
      assert_equal [
        {"limit" => "100"},
        {"limit" => "100", "since" => "100"},
      ], server.calls.map { |call| URI::Params.parse(call.query || "").to_h }
    end
  end

  def test_printer_models_with_a_non_id_sort_at_the_page_cap_reads_one_page
    with_server do |server|
      seed(server, "printer-models", 150)

      code, output, error = run_cli(
        ["printer-models", "list", "--sort=name", "--limit=100", "--format=json"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal 1, server.calls.size
      assert_equal "100", last_params(server)["limit"]?
      assert_equal "name", last_params(server)["sort"]?
      assert_equal 100, JSON.parse(output).as_a.size
    end
  end

  def test_printer_models_allows_the_id_sort_with_a_limit_above_the_page_cap
    with_server do |server|
      seed(server, "printer-models", 250)

      code, output, error = run_cli(
        ["printer-models", "list", "--sort=id", "--limit=120", "--format=json"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal (1..120).map(&.to_s), ids(output)
      sent = server.calls.map { |call| URI::Params.parse(call.query || "").to_h }
      assert_equal 2, sent.size
      assert_equal "100", sent[0]["limit"]?
      assert_equal "20", sent[1]["limit"]?
      assert_equal "100", sent[1]["since"]?
      assert_includes ["id", nil], sent[1]["sort"]?
    end
  end

  def test_printer_models_rejects_a_non_id_sort_with_a_limit_above_the_page_cap
    ["--sort=name", "--sort=-id", "--sort=id,name"].each do |sort|
      with_server do |server|
        code, output, error = run_cli(
          ["printer-models", "list", "--limit=120", sort],
          api_env(server),
        )

        assert_equal 2, code, sort
        assert_empty output, sort
        assert_includes error, "--limit above 100", sort
        assert_empty server.calls, sort
      end
    end
  end

  def test_printer_models_type_filter_paginates_with_the_id_cursor
    with_server do |server|
      seed_typed_models(server, 300)

      code, output, error = run_cli(
        ["printer-models", "list", "--type=FDM", "--format=json"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal 30, JSON.parse(output).as_a.size
      assert_equal [
        {"limit" => "30", "type" => "0"},
      ], server.calls.map { |call| URI::Params.parse(call.query || "").to_h }

      server.calls.clear
      code, output, error = run_cli(
        ["printer-models", "list", "--type=FDM", "--limit=120", "--format=json"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal 120, JSON.parse(output).as_a.size
      assert_equal [
        {"limit" => "100", "type" => "0"},
        {"limit" => "20", "since" => "199", "type" => "0"},
      ], server.calls.map { |call| URI::Params.parse(call.query || "").to_h }

      server.calls.clear
      code, output, error = run_cli(["printer-models", "list", "--type=FDM"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 30 of 150 printer-models", output.lines.first
    end
  end

  def test_printer_models_type_filter_forwards_the_sort
    with_server do |server|
      seed_typed_models(server, 300)
      expected = sorted_fdm_names(server).first(100)

      code, output, error = run_cli(
        ["printer-models", "list", "--type=FDM", "--sort=name", "--limit=100", "--format=json"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal expected, JSON.parse(output).as_a.map(&.["name"].as_s)
      assert_equal [
        {"limit" => "100", "sort" => "name", "type" => "0"},
      ], server.calls.map { |call| URI::Params.parse(call.query || "").to_h }
    end
  end

  def test_printer_models_type_filter_sorts_before_the_limit
    with_server do |server|
      seed_typed_models(server, 150)
      expected = sorted_fdm_names(server).first(5)

      code, output, error = run_cli(
        ["printer-models", "list", "--type=FDM", "--sort=name", "--limit=5"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 5 of 75 printer-models", output.lines.first
      assert_equal [
        {"limit" => "5", "sort" => "name", "type" => "0"},
      ], server.calls.map { |call| URI::Params.parse(call.query || "").to_h }

      server.calls.clear
      code, output, error = run_cli(
        ["printer-models", "list", "--type=FDM", "--sort=name", "--limit=5", "--format=json"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal expected, JSON.parse(output).as_a.map(&.["name"].as_s)
    end
  end

  def test_printer_models_reject_invalid_since_before_reading_the_api
    {"", "-1", "abc", "9223372036854775808"}.each do |value|
      with_server do |server|
        code, output, error = run_cli(["printer-models", "list", "--since=#{value}"], api_env(server))

        assert_equal 2, code
        assert_empty output
        assert_includes error, "--since"
        assert_empty server.calls
      end
    end
  end

  def test_printer_manufacturers_sort_before_applying_the_limit
    with_server do |server|
      server.printer_manufacturer_records.clear
      server.printer_manufacturer_records << JSON.parse(%({"id": 1, "name": "Charlie"}))
      server.printer_manufacturer_records << JSON.parse(%({"id": 2, "name": "Alpha"}))
      server.printer_manufacturer_records << JSON.parse(%({"id": 3, "name": "Bravo"}))

      {"--sort=name" => "Alpha", "--sort=-name" => "Charlie"}.each do |sort, expected_name|
        code, output, error = run_cli(["printer-manufacturers", "list", sort, "--limit=1"], api_env(server))

        assert_equal 0, code
        assert_empty error
        assert_equal "Showing 1 of 3 printer-manufacturers", output.lines.first
        assert_includes output, expected_name

        code, output, error = run_cli(
          ["printer-manufacturers", "list", sort, "--limit=1", "--format=json"],
          api_env(server),
        )

        assert_equal 0, code
        assert_empty error
        parsed = JSON.parse(output).as_a
        assert_equal 1, parsed.size
        assert_equal expected_name, parsed.first["name"].as_s
      end
    end
  end

  def test_fulfillment_lists_paginate_large_limits_in_order
    ["fulfillment-requests", "fulfillment-reports"].each do |resource|
      with_server do |server|
        seed(server, resource, 260)
        expected_queries = [
          "page=1&per_page=100",
          "page=2&per_page=100",
          "page=3&per_page=100",
        ]

        code, output, error = run_cli([resource, "list", "--limit=250", "--format=json"], api_env(server))

        assert_equal 0, code
        assert_empty error
        assert_equal (1..250).map(&.to_s), ids(output)
        assert_equal expected_queries, queries(server)

        server.calls.clear
        code, output, error = run_cli([resource, "list", "--limit=250"], api_env(server))

        assert_equal 0, code
        assert_empty error
        assert_equal "Showing 250 of 260 #{resource}", output.lines.first
        assert_equal expected_queries, queries(server)
      end
    end
  end

  def test_requests_paginates_a_limit_above_its_page_cap
    with_server do |server|
      seed(server, "requests", 130)

      code, output, error = run_cli(["requests", "list", "--limit=120", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal (1..120).map(&.to_s), ids(output)
      assert_equal [
        "page=1&per_page=50",
        "page=2&per_page=50",
        "page=3&per_page=50",
      ], queries(server)

      server.calls.clear
      code, output, error = run_cli(["requests", "list", "--limit=120"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 120 of 130 requests", output.lines.first
      assert_equal [
        "page=1&per_page=50",
        "page=2&per_page=50",
        "page=3&per_page=50",
      ], queries(server)
    end
  end

  def test_huge_limit_stops_once_the_available_records_are_exhausted
    with_server do |server|
      seed(server, "fulfillment-requests", 230)
      expected_queries = [
        "page=1&per_page=100",
        "page=2&per_page=100",
        "page=3&per_page=100",
      ]

      code, output, error = run_cli(
        ["fulfillment-requests", "list", "--limit=1000000", "--format=json"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal (1..230).map(&.to_s), ids(output)
      assert_equal expected_queries, queries(server)

      server.calls.clear
      code, output, error = run_cli(
        ["fulfillment-requests", "list", "--limit=1000000"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 230 of 230 fulfillment-requests", output.lines.first
      assert_equal expected_queries, queries(server)
    end
  end

  def test_a_limit_above_the_page_cap_starts_at_the_first_page
    with_server do |server|
      seed(server, "fulfillment-requests", 500)

      code, output, error = run_cli(
        ["fulfillment-requests", "list", "--limit=150", "--format=json"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal (1..150).map(&.to_s), ids(output)
      assert_equal [
        "page=1&per_page=100",
        "page=2&per_page=100",
      ], queries(server)
    end
  end

  def test_limit_on_an_exact_page_multiple_stops_without_another_request
    with_server do |server|
      seed(server, "fulfillment-requests", 200)
      expected_queries = [
        "page=1&per_page=100",
        "page=2&per_page=100",
      ]

      code, output, error = run_cli(
        ["fulfillment-requests", "list", "--limit=1000", "--format=json"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal (1..200).map(&.to_s), ids(output)
      assert_equal expected_queries, queries(server)

      server.calls.clear
      code, output, error = run_cli(
        ["fulfillment-requests", "list", "--limit=1000"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 200 of 200 fulfillment-requests", output.lines.first
      assert_equal expected_queries, queries(server)
    end
  end

  def test_pagination_stops_after_a_partial_page_even_when_the_api_claims_more
    partial_page = (101..120).map { |id| JSON.parse({"id" => id}.to_json) }

    with_short_list_stub(partial_page) do |url, received|
      env = {"DRAR_API_URL" => url, "DRAR_ACCESS_TOKEN" => "test-token"}
      code, output, error = run_cli(
        ["fulfillment-requests", "list", "--limit=150", "--format=json"],
        env,
      )

      assert_equal 0, code
      assert_empty error
      assert_equal (1..120).map(&.to_s), ids(output)
      assert_equal ["page=1&per_page=100", "page=2&per_page=100"], received
    end
  end

  def test_pagination_stops_after_an_empty_page_even_when_the_api_claims_more
    with_short_list_stub([] of JSON::Any) do |url, received|
      env = {"DRAR_API_URL" => url, "DRAR_ACCESS_TOKEN" => "test-token"}
      code, output, error = run_cli(
        ["fulfillment-requests", "list", "--limit=150", "--format=json"],
        env,
      )

      assert_equal 0, code
      assert_empty error
      assert_equal (1..100).map(&.to_s), ids(output)
      assert_equal ["page=1&per_page=100", "page=2&per_page=100"], received
    end
  end

  def test_printers_empty_envelope_prints_no_records
    with_json_stub(%({"results":[],"total_count":0,"total_pages":0})) do |url|
      env = {"DRAR_API_URL" => url, "DRAR_ACCESS_TOKEN" => "test-token"}

      code, output, error = run_cli(["printers", "list"], env)

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 0 of 0 printers\nNo records.\n", output

      code, output, error = run_cli(["printers", "list", "--format=json"], env)

      assert_equal 0, code
      assert_empty error
      assert_equal "[]\n", output
    end
  end

  def test_printers_missing_or_unknown_envelope_prints_no_records
    [%({}), %({"printers":[]})].each do |body|
      with_json_stub(body) do |url|
        env = {"DRAR_API_URL" => url, "DRAR_ACCESS_TOKEN" => "test-token"}

        code, output, error = run_cli(["printers", "list"], env)

        assert_equal 0, code
        assert_empty error
        assert_equal "Showing 0 of 0 printers\nNo records.\n", output

        code, output, error = run_cli(["printers", "list", "--format=json"], env)

        assert_equal 0, code
        assert_empty error
        assert_equal "[]\n", output
      end
    end
  end

  def test_printers_help_documents_the_default_limit_without_page_flag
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

  def test_local_catalog_help_documents_the_shared_default_limit_without_page_flags
    ["printer-models", "printer-manufacturers"].each do |resource|
      code, output, error = run_cli([resource, "list", "--help"], no_env)

      assert_equal 0, code
      assert_empty error

      limit_line = output.lines.find(&.includes?("--limit=N"))
      assert limit_line, "the help does not list --limit=N for #{resource}"
      assert_includes limit_line.not_nil!, "default 30"
      refute_includes output, "--page"
      refute_includes output, "--per-page"
    end
  end
end
