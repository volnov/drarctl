require "http/server"
require "json"
require "minitest/autorun"
require "socket"
require "uri"

require "../../cli"
require "../test_helper"

# :nodoc:
class CLICommandsFulfillmentReportsTest < Minitest::Test
  include Drar::CLI::TestHelper

  RESET  = "\e[0m"
  BOLD   = "\e[1m"
  DIM    = "\e[2m"
  KEY    = "\e[1;34m"
  ACCENT = "\e[1;36m"

  def no_env : Hash(String, String)
    Hash(String, String).new
  end

  # The value of the first top-level `key  value` line, or nil when the field
  # is not printed at all.
  private def flat_field(output : String, key : String) : String?
    line = output.lines.find { |candidate| candidate == key || candidate.starts_with?("#{key} ") }
    return unless line

    line[key.size..].strip
  end

  # The lines under the *title* section title indented by *indent* spaces, up
  # to the next line indented less.
  private def section(output : String, title : String, indent : Int32 = 0) : Array(String)
    lines = output.lines
    prefix = " " * indent
    start = lines.index { |line| line == "#{prefix}#{title}" }
    assert start, "missing section #{title.inspect} at indent #{indent} in:\n#{output}"
    return [] of String unless start

    body = lines[(start + 1)..]
    stop = body.index { |line| !line.empty? && !line.starts_with?(prefix + "  ") }
    stop ? body[0, stop] : body
  end

  # How many leading spaces *line* has.
  private def indent_of(line : String) : Int32
    line.size - line.lstrip.size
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

  def test_list_in_color_styles_reference_cells
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-reports", "list", "--color"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_includes output, "#{ACCENT}20#{RESET}"
      assert_includes output, "#{ACCENT}1#{RESET}"
      assert_includes output, "#{ACCENT}20450000000000#{RESET}"
      refute_includes output, "#{ACCENT}np#{RESET}"
    end
  end

  def test_list_plain_output_has_no_ansi_escapes
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-reports", "list", "--no-color"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      refute_includes output, "\e["
      assert_includes output, "REQUEST  QUANTITY_SENT  TTN"
    end
  end

  def test_get_in_color_styles_reference_fields
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-reports", "get", "20", "--color"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_includes output, "#{KEY}id#{RESET}               #{ACCENT}20#{RESET}"
      assert_includes output, "#{KEY}ttn#{RESET}              #{ACCENT}20450000000000#{RESET}"
      assert_includes output, "#{DIM}2026-11-30T12:00:00Z#{RESET}"
      assert_includes output, "#{BOLD}request#{RESET}"
      assert_includes output, "  #{KEY}id#{RESET}  #{ACCENT}1#{RESET}"
      refute_includes output, "#{ACCENT}np#{RESET}"
      refute_includes output, %({"id":1})
    end
  end

  def test_get_plain_output_has_no_ansi_escapes
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-reports", "get", "20", "--no-color"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      refute_includes output, "\e["
      assert_includes output, "request\n  id  1\n"
      assert_includes output, "ttn              20450000000000"
      refute_includes output, %({"id":1})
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

      scalars = <<-TEXT
        id               20
        quantity_sent    2
        ttn              20450000000000
        shipping_method  np
        created_at       2026-11-30T12:00:00Z
        TEXT

      assert_equal 0, code
      assert_empty error
      assert_equal scalars.lines, output.lines.first(scalars.lines.size)
      assert_equal ["  id  1"], section(output, "request")
      assert_equal ["  id  10"], section(output, "fulfillment_request")
      refute_includes output, %({"id":1})
      refute_includes output, %({"id":10})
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
      assert_equal %({"id":10}), parsed["fulfillment_request"].as_s
      assert_equal "20450000000000", parsed["ttn"].as_s
      assert_equal "np", parsed["shipping_method"].as_s
    end
  end

  def test_get_in_markdown_is_a_one_row_table
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-reports", "get", "20", "--format=markdown"],
        api_env(server),
      )
      lines = output.chomp.split("\n")

      assert_equal 0, code
      assert_empty error
      assert_equal 3, lines.size
      headings = markdown_cells(lines[0])
      cells = markdown_cells(lines[2])
      assert_equal %w[id request quantity_sent ttn shipping_method created_at fulfillment_request].sort, headings.sort
      assert_equal "20", cells[headings.index("id").not_nil!]
      assert_equal %({"id":1}), cells[headings.index("request").not_nil!]
      assert_equal "2", cells[headings.index("quantity_sent").not_nil!]
      assert_equal "20450000000000", cells[headings.index("ttn").not_nil!]
      assert_equal "np", cells[headings.index("shipping_method").not_nil!]
      assert_equal "2026-11-30T12:00:00Z", cells[headings.index("created_at").not_nil!]
      assert_equal %({"id":10}), cells[headings.index("fulfillment_request").not_nil!]
    end
  end

  def test_list_filters_by_fulfillment_request_id_matching_top_level_or_nested
    with_server do |server|
      server.fulfillment_report_records.clear
      server.fulfillment_report_records << JSON.parse(%({"id": 30, "fulfillment_request_id": 10, "request": {"id": 1}, "quantity_sent": 1, "ttn": "20450000000030", "shipping_method": "np", "created_at": "2026-12-01T00:00:00Z"}))
      server.fulfillment_report_records << JSON.parse(%({"id": 31, "fulfillment_request": {"id": 11}, "request": {"id": 2}, "quantity_sent": 2, "ttn": "20450000000031", "shipping_method": "np", "created_at": "2026-12-02T00:00:00Z"}))
      server.fulfillment_report_records << JSON.parse(%({"id": 32, "fulfillment_request": {"id": 10}, "request": {"id": 1}, "quantity_sent": 3, "ttn": "20450000000032", "shipping_method": "datn", "created_at": "2026-12-03T00:00:00Z"}))
      server.fulfillment_report_records << JSON.parse(%({"id": 33, "fulfillment_request_id": 11, "request": {"id": 2}, "quantity_sent": 4, "ttn": "20450000000033", "shipping_method": "np", "created_at": "2026-12-04T00:00:00Z"}))

      code, output, error = run_cli(
        ["fulfillment-reports", "list", "--fulfillment-request-id=10", "--format=json"],
        api_env(server),
      )
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert_equal ["30", "32"], parsed.as_a.map(&.["id"].as_s)
      query = URI::Params.parse(server.calls.last.query || "")
      assert_equal "10", query["fulfillment_request_id"]
      assert_equal "1", query["page"]
      assert_equal "30", query["per_page"]

      code, output, error = run_cli(
        ["fulfillment-reports", "list", "--fulfillment-request-id=10"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_includes output, "Showing 2 of 2 fulfillment-reports"
      assert_includes output, "30"
      assert_includes output, "32"
      refute_includes output, "31"
      refute_includes output, "33"
    end
  end

  def test_list_filters_locally_when_server_returns_unfiltered_fulfillment_reports
    calls = [] of Tuple(String, String)
    body = <<-JSON
      {"total_pages":1,"total_count":6,"results":[
        {"id": 70, "fulfillment_request_id": 10, "request": {"id": 1}, "quantity_sent": 1, "ttn": "20450000000070", "shipping_method": "np", "created_at": "2026-12-01T00:00:00Z"},
        {"id": 71, "fulfillment_request": {"id": 10}, "request": {"id": 1}, "quantity_sent": 2, "ttn": "20450000000071", "shipping_method": "np", "created_at": "2026-12-02T00:00:00Z"},
        {"id": 72, "fulfillment_request": null, "request": {"id": 1}, "quantity_sent": 3, "ttn": "20450000000072", "shipping_method": "np", "created_at": "2026-12-03T00:00:00Z"},
        {"id": 73, "request": {"id": 1}, "quantity_sent": 4, "ttn": "20450000000073", "shipping_method": "np", "created_at": "2026-12-04T00:00:00Z"},
        {"id": 74, "fulfillment_request": {"id": 11}, "request": {"id": 1}, "quantity_sent": 5, "ttn": "20450000000074", "shipping_method": "np", "created_at": "2026-12-05T00:00:00Z"},
        {"id": 75, "fulfillment_request_id": 11, "request": {"id": 1}, "quantity_sent": 6, "ttn": "20450000000075", "shipping_method": "np", "created_at": "2026-12-06T00:00:00Z"}
      ]}
      JSON
    stub = HTTP::Server.new do |context|
      calls << {context.request.path, context.request.query || ""}
      context.response.content_type = "application/json"
      context.response.print(body)
    end
    address = stub.bind_tcp("127.0.0.1", 0)
    spawn { stub.listen unless stub.closed? }

    begin
      env = {
        "DRAR_API_URL"      => "http://#{address.address}:#{address.port}",
        "DRAR_ACCESS_TOKEN" => "some-token",
      }
      code, output, error = run_cli(
        ["fulfillment-reports", "list", "--fulfillment-request-id=10", "--format=json"],
        env,
      )
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert_equal ["70", "71"], parsed.as_a.map(&.["id"].as_s)
      query = URI::Params.parse(calls.last[1])
      assert_equal "10", query["fulfillment_request_id"]
      assert_equal "1", query["page"]
      assert_equal "30", query["per_page"]

      calls.clear
      code, output, error = run_cli(
        ["fulfillment-reports", "list", "--fulfillment-request-id=10"],
        env,
      )

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 2 of 2 fulfillment-reports", output.lines.first
      rows = output.lines[3..].map(&.split(/\s+/, 2).first)
      assert_equal ["70", "71"], rows
      refute_includes output, "fulfillment_request_id"
    ensure
      stub.close
    end
  end

  # A report with every shape the detail view has to tell apart: nested objects,
  # arrays of objects, an array of scalars, empty values and a nil.
  private def seed_rich_report(server : Drar::Fake::Server) : Nil
    server.fulfillment_report_records << JSON.parse(<<-JSON)
      {
        "id": 22,
        "request": {"id": 1},
        "quantity_sent": 3,
        "ttn": null,
        "shipping_method": "np",
        "fulfillment_request_comment": null,
        "fulfillment_request": {
          "id": 10,
          "created_at": "2026-11-30T10:00:00Z",
          "internal_note": null,
          "quality_checks": [
            {"id": 71, "filename": "check-one.jpg", "url": "https://files.example.test/checks/71.jpg"},
            {"id": 72, "filename": "check-two.jpg", "url": "https://files.example.test/checks/72.jpg"}
          ]
        },
        "request_product": {"code": "PRD-7", "name": "Tourniquet"},
        "images": [
          {"id": 31, "filename": "photo.jpg", "url": "https://files.example.test/attachments/31/photo.jpg"}
        ],
        "tracking_entries": [
          {"id": 41, "tracking_number": "20450000000009", "status": "in_transit", "updated_at": 1730000000}
        ],
        "tags": ["fragile", "priority"],
        "mixed": ["plain", {"id": 5}, ["nested"], null],
        "created_at": "2026-12-01T09:00:00Z"
      }
      JSON
  end

  def test_get_in_text_renders_nested_objects_and_arrays_as_sections
    with_server do |server|
      seed_rich_report(server)

      code, output, error = run_cli(["fulfillment-reports", "get", "22"], api_env(server))

      assert_equal 0, code
      assert_empty error

      titles = %w[request fulfillment_request request_product images tracking_entries tags mixed]
      titles.each do |title|
        assert_includes output.lines, title, "missing section #{title}:\n#{output}"
      end
      title_indexes = titles.map { |title| output.lines.index(title).not_nil! }
      assert_equal title_indexes.sort, title_indexes, "sections should keep API order:\n#{output}"

      request_lines = section(output, "request")
      assert request_lines.any?(&.matches?(/\A  id\s+1\z/))

      fulfillment_lines = section(output, "fulfillment_request")
      assert fulfillment_lines.any?(&.matches?(/\A  id\s+10\z/))
      assert fulfillment_lines.any? { |line| line.matches?(/\A  created_at\s+2026-11-30T10:00:00Z\z/) }
      id_line = fulfillment_lines.find(&.matches?(/\A  id\s+10\z/)).not_nil!
      created_at_line = fulfillment_lines.find(&.matches?(/\A  created_at\s+/)).not_nil!
      assert_equal id_line.index("10"), created_at_line.index("2026-11-30T10:00:00Z")
      refute fulfillment_lines.any?(&.matches?(/\A  internal_note(?:\s|\z)/)),
        "a nil field inside a section should be omitted:\n#{fulfillment_lines.join("\n")}"

      checks = section(output, "quality_checks", indent: 2)
      assert checks.any?(&.lstrip.matches?(/\A- id\s+71\z/))
      assert checks.any?(&.lstrip.matches?(/\A- id\s+72\z/))
      assert checks.any? { |line| line.lstrip.matches?(/\Afilename\s+check-one\.jpg\z/) }
      assert checks.any? { |line| line.lstrip.matches?(/\Aurl\s+https:\/\/files\.example\.test\/checks\/71\.jpg\z/) }

      images = section(output, "images")
      entry = images.find(&.lstrip.starts_with?("- "))
      assert entry, "an array entry should start with - :\n#{images.join("\n")}"
      filename_line = images.find(&.lstrip.starts_with?("filename "))
      assert filename_line, "the image filename should be in its entry:\n#{images.join("\n")}"
      assert_equal indent_of(entry.not_nil!) + 2, indent_of(filename_line.not_nil!)
      assert_equal entry.not_nil!.index("31"), filename_line.not_nil!.index("photo.jpg")
      assert images.any?(&.lstrip.matches?(/\A- id\s+31\z/))
      assert images.any? { |line| line.lstrip.matches?(/\Aurl\s+https:\/\/files\.example\.test\/attachments\/31\/photo\.jpg\z/) }

      tracking = section(output, "tracking_entries")
      assert tracking.any?(&.lstrip.matches?(/\A- id\s+41\z/))
      assert tracking.any? { |line| line.lstrip.matches?(/\Atracking_number\s+20450000000009\z/) }
      assert tracking.any? { |line| line.lstrip.matches?(/\Aupdated_at\s+2024-10-27T03:33:20Z\z/) }
      refute tracking.any?(&.includes?("1730000000")), "the epoch should be shown as RFC 3339:\n#{tracking.join("\n")}"

      product = section(output, "request_product")
      assert product.any?(&.matches?(/\A  code\s+PRD-7\z/))
      assert product.any?(&.matches?(/\A  name\s+Tourniquet\z/))

      tags = section(output, "tags")
      assert tags.any? { |line| line.lstrip == "- fragile" }
      assert tags.any? { |line| line.lstrip == "- priority" }

      mixed = section(output, "mixed")
      assert mixed.any? { |line| line.lstrip == "- plain" }
      assert mixed.any?(&.lstrip.matches?(/\A- id\s+5\z/))
      marker = mixed.index { |line| line.lstrip == "-" }
      assert marker, "a nested array should print a marker line:\n#{mixed.join("\n")}"
      assert mixed[(marker.not_nil! + 1)..].any? { |line| line.lstrip == "- nested" }
      refute mixed.any?(&.includes?("null")), "null entries should be skipped:\n#{mixed.join("\n")}"

      assert_equal "", flat_field(output, "ttn")
      assert_equal "", flat_field(output, "fulfillment_request_comment")

      output.each_line do |line|
        refute_includes line, "{\""
        refute_includes line, "\"id\":"
        refute_includes line, "[{"
        refute_includes line, "null"
      end
    end
  end

  def test_get_in_json_keeps_nested_values_as_compact_json_strings
    with_server do |server|
      seed_rich_report(server)

      code, output, error = run_cli(
        ["fulfillment-reports", "get", "22", "--format=json"],
        api_env(server),
      )
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert_equal "22", parsed["id"].as_s
      assert_equal %({"id":1}), parsed["request"].as_s
      assert_equal %({"code":"PRD-7","name":"Tourniquet"}), parsed["request_product"].as_s
      assert parsed["fulfillment_request"].as_s.includes?(%("quality_checks":[{"id":71))
      assert_nil parsed["ttn"].raw
      assert_nil parsed["fulfillment_request_comment"].raw

      images = parsed["images"].as_a
      assert_equal 1, images.size
      assert images.first.as_s.starts_with?(%({"id":31))

      tracking = parsed["tracking_entries"].as_a
      assert_equal 1, tracking.size
      assert tracking.first.as_s.includes?(%("tracking_number":"20450000000009"))

      assert_equal ["fragile", "priority"], parsed["tags"].as_a.map(&.as_s)
    end
  end

  def test_get_in_markdown_keeps_nested_values_as_compact_json_cells
    with_server do |server|
      seed_rich_report(server)

      code, output, error = run_cli(
        ["fulfillment-reports", "get", "22", "--format=markdown"],
        api_env(server),
      )
      lines = output.chomp.split("\n")

      assert_equal 0, code
      assert_empty error
      assert_equal 3, lines.size
      headings = markdown_cells(lines[0])
      cells = markdown_cells(lines[2])
      assert_equal %({"id":1}), cells[headings.index("request").not_nil!]
      assert cells[headings.index("fulfillment_request").not_nil!].starts_with?(%({"id":10))
      assert cells[headings.index("images").not_nil!].starts_with?(%({"id":31))
      assert_equal "fragile, priority", cells[headings.index("tags").not_nil!]
    end
  end

  def test_get_in_text_omits_empty_sections_and_nested_empty_sections
    with_server do |server|
      server.fulfillment_report_records << JSON.parse(<<-JSON)
        {
          "id": 23,
          "request": {},
          "quantity_sent": 1,
          "request_product": {"images": []},
          "fulfillment_request": {"id": 10, "quality_checks": [], "internal_note": null},
          "images": [],
          "tracking_entries": [],
          "created_at": "2026-12-01T09:00:00Z"
        }
        JSON

      code, output, error = run_cli(["fulfillment-reports", "get", "23"], api_env(server))

      assert_equal 0, code
      assert_empty error

      ["request", "request_product", "images", "tracking_entries"].each do |name|
        refute output.lines.any? { |line| line == name || line.starts_with?("#{name} ") },
          "#{name} should not be rendered:\n#{output}"
      end
      ["quality_checks", "internal_note"].each do |name|
        refute output.lines.any? { |line| line.lstrip == name || line.lstrip.starts_with?("#{name} ") },
          "#{name} should not be rendered:\n#{output}"
      end

      assert_includes output, "fulfillment_request\n  id  10\n"
      assert_equal "1", flat_field(output, "quantity_sent")
      refute_includes output, "null"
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
    ["0", "-1", "abc", "1.5"].each do |id|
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

      assert_equal "21", flat_field(output, "id")
      assert_equal "5", flat_field(output, "quantity_sent")
      assert_equal "", flat_field(output, "ttn")
      assert_equal "np", flat_field(output, "shipping_method")
      assert_equal "Looks good", flat_field(output, "fulfillment_request_comment")
      refute_nil flat_field(output, "created_at")

      assert_includes output, "fulfillment_request\n  id  10\n"
      assert_includes output, "request\n  id  1\n"
      assert_includes output, "request_product\n  name_uk  Tourniquet\n"

      ["images", "check_quality_images", "tracking_entries"].each do |field|
        refute output.lines.any? { |line| line.rstrip == field },
          "empty #{field} should not be a section:\n#{output}"
      end
      refute_includes output, "{\""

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
      assert_equal %({"id":10}), parsed["fulfillment_request"].as_s
      assert_equal %({"id":1}), parsed["request"].as_s
      assert_equal %({"name_uk":"Tourniquet"}), parsed["request_product"].as_s
      assert_empty parsed["images"].as_a
      assert_empty parsed["check_quality_images"].as_a
      assert_empty parsed["tracking_entries"].as_a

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

      cells = markdown_cells(lines[2])
      assert_equal %({"id":10}), cells[header.index("fulfillment_request").not_nil!]
      assert_equal %({"id":1}), cells[header.index("request").not_nil!]
      assert_equal %({"name_uk":"Tourniquet"}), cells[header.index("request_product").not_nil!]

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

  def test_create_404_explains_the_missing_request_and_the_write_scope
    with_server do |server|
      server.path_failures["/api/fulfillment_reports"] = {
        HTTP::Status::NOT_FOUND,
        %({"success":false,"error":{"code":"not_found","message":"Not Found"}}),
      }

      code, output, error = run_cli(
        ["fulfillment-reports", "create", "--fulfillment-request-id=10", "--quantity=5"],
        api_env(server),
      )

      assert_equal 1, code
      assert_empty output
      assert_includes error, "Not Found"
      assert_includes error, "manage:requests"
      assert_includes error, "drarctl auth login"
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
    ["0", "-1", "abc", "1.5"].each do |id|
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

      assert_equal "20", flat_field(output, "id")
      assert_equal "5", flat_field(output, "quantity_sent")
      assert_equal "20450000000001", flat_field(output, "ttn")
      assert_equal "untracked", flat_field(output, "ttn_status")
      assert_equal "np", flat_field(output, "shipping_method")
      assert_equal "Looks good", flat_field(output, "fulfillment_request_comment")
      assert_equal "2026-11-30T12:00:00Z", flat_field(output, "created_at")

      refute output.lines.any?(&.starts_with?("request  {"))
      refute_includes output, %({"id":1})
      assert_includes output, "request\n  id  1\n"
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
        id request fulfillment_request quantity_sent ttn ttn_status shipping_method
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
        id request fulfillment_request quantity_sent ttn ttn_status shipping_method
        fulfillment_request_comment created_at
      ].each do |field|
        assert_includes header, field
      end
      assert_includes lines[1], "---:"
      assert_includes lines[2], "20"
      assert_includes lines[2], "20450000000001"
      assert_includes lines[2], "np"
      assert_includes lines[2], "Looks good"

      cells = markdown_cells(lines[2])
      assert_equal %({"id":1}), cells[header.index("request").not_nil!]
      assert_equal %({"id":10}), cells[header.index("fulfillment_request").not_nil!]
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

  def test_update_404_explains_the_missing_record_and_the_write_scope
    with_server do |server|
      server.path_failures["/api/fulfillment_reports/20"] = {
        HTTP::Status::NOT_FOUND,
        %({"success":false,"error":{"code":"not_found","message":"Not Found"}}),
      }

      code, output, error = run_cli(
        ["fulfillment-reports", "update", "20", "--ttn=20450000000001"],
        api_env(server),
      )

      assert_equal 1, code
      assert_empty output
      assert_includes error, "Not Found"
      assert_includes error, "manage:requests"
      assert_includes error, "drarctl auth login"
    end

    with_server do |server|
      server.path_failures["/api/fulfillment_reports/20"] = {
        HTTP::Status::INTERNAL_SERVER_ERROR,
        %({"success":false,"error":{"code":"failure","message":"the API refused the request"}}),
      }

      code, output, error = run_cli(
        ["fulfillment-reports", "update", "20", "--ttn=20450000000001"],
        api_env(server),
      )

      assert_equal 1, code
      assert_empty output
      assert_includes error, "the API refused the request"
      refute_includes error, "manage:requests"
      refute_includes error, "drarctl auth login"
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

  alias MultipartPart = NamedTuple(headers: Hash(String, String), body: String)

  private def with_temp_file(name : String, content : String = "image-bytes", &)
    directory = File.join(Dir.tempdir, "drarctl-cli-report-attach-test-#{Process.pid}-#{Random::Secure.hex(8)}")
    Dir.mkdir_p(directory)
    path = File.join(directory, name)
    File.write(path, content)

    begin
      yield path
    ensure
      FileUtils.rm_rf(directory)
    end
  end

  private def with_sparse_file(name : String, size : UInt64, &)
    directory = File.join(Dir.tempdir, "drarctl-cli-report-attach-test-#{Process.pid}-#{Random::Secure.hex(8)}")
    Dir.mkdir_p(directory)
    path = File.join(directory, name)
    File.open(path, "w", &.truncate(size))

    begin
      yield path
    ensure
      FileUtils.rm_rf(directory)
    end
  end

  private def with_temp_directory(&)
    directory = File.join(Dir.tempdir, "drarctl-cli-report-attach-dir-#{Process.pid}-#{Random::Secure.hex(8)}")
    Dir.mkdir_p(directory)

    begin
      yield directory
    ensure
      FileUtils.rm_rf(directory)
    end
  end

  private def multipart_parts(body : String, content_type : String) : Array(MultipartPart)
    match = content_type.match(/boundary=([^;]+)/)
    raise "no multipart boundary in #{content_type.inspect}" unless match

    boundary = match[1].strip('"')
    delimiter = "--#{boundary}"
    parts = [] of MultipartPart

    body.split(delimiter).each do |chunk|
      next if chunk.empty?
      next if chunk.starts_with?("--")

      chunk = chunk.sub(/\A\r\n/, "")
      split_at = chunk.index("\r\n\r\n")
      next unless split_at

      headers_text = chunk[0, split_at]
      content = chunk[(split_at + 4)..].chomp("\r\n")
      headers = {} of String => String
      headers_text.split("\r\n").each do |line|
        name, colon, value = line.partition(':')
        next unless colon == ":"
        headers[name.strip.downcase] = value.strip
      end
      parts << {headers: headers, body: content}
    end

    parts
  end

  private def multipart_fields(parts : Array(MultipartPart)) : Hash(String, String)
    fields = {} of String => String
    parts.each do |part|
      disposition = part[:headers]["content-disposition"]?
      next unless disposition
      next if disposition.includes?(%(name="file"))

      if match = disposition.match(/name="([^"]+)"/)
        fields[match[1]] = part[:body]
      end
    end

    fields
  end

  private def multipart_file_part(parts : Array(MultipartPart)) : MultipartPart
    part = parts.find do |candidate|
      disposition = candidate[:headers]["content-disposition"]?
      disposition && disposition.includes?(%(name="file"))
    end
    assert part, "missing multipart file part"
    part.not_nil!
  end

  private def markdown_cells(line : String) : Array(String)
    line[1, line.size - 2].split('|').map(&.strip)
  end

  private def seed_report_attachment(server : Drar::Fake::Server, id : Int32) : Nil
    record = JSON.parse({
      "id"           => id,
      "filename"     => "photo.jpg",
      "content_type" => "image/jpeg",
      "byte_size"    => 11,
      "url"          => "https://files.example.test/attachments/#{id}/photo.jpg",
      "created_at"   => "2026-12-01T10:00:00Z",
    }.to_json)
    server.attachment_records << record
    server.fulfillment_report_records.first.as_h["images"] = JSON.parse("[#{record.to_json}]")
  end

  def test_upload_and_remove_are_registered_under_fulfillment_reports
    commands = Drar::CLI::COMMANDS.select { |command| command.resource == "fulfillment-reports" }
    upload = commands.find { |command| command.action == "upload" }
    remove = commands.find { |command| command.action == "remove" }

    refute_nil upload
    assert_equal "Upload an image to a fulfillment report", upload.not_nil!.summary
    refute_nil remove
    assert_equal "Remove an uploaded image attachment from a fulfillment report", remove.not_nil!.summary
    refute commands.any? { |command| command.action == "attach-image" }
    refute commands.any? { |command| command.action == "remove-image" }
  end

  def test_upload_help_names_the_argument_summary_file_flag_and_example
    code, output, error = run_cli(["fulfillment-reports", "upload", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "Usage: drarctl fulfillment-reports upload <id> [flags]"
    assert_includes output, "Upload an image to a fulfillment report"
    assert_includes output, "--file"
    assert_includes output, "drarctl fulfillment-reports upload 20 --file=photo.jpg"
  end

  def test_remove_help_names_the_argument_summary_and_has_no_file_flag
    code, output, error = run_cli(["fulfillment-reports", "remove", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "Usage: drarctl fulfillment-reports remove <attachment-id> [flags]"
    assert_includes output, "Remove an uploaded image attachment from a fulfillment report"
    refute_includes output, "--file"
  end

  def test_the_resource_help_lists_upload_and_remove
    code, output, error = run_cli(["fulfillment-reports", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "upload:"
    assert_includes output, "Upload an image to a fulfillment report"
    assert_includes output, "remove:"
    assert_includes output, "Remove an uploaded image attachment from a fulfillment report"
    refute_includes output, "attach-image:"
    refute_includes output, "remove-image:"
  end

  def test_upload_needs_one_argument_and_takes_one_argument
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-reports", "upload"],
        signed_out_env(server),
      )

      assert_equal 2, code
      assert_empty output
      assert_match "fulfillment-reports upload needs one argument", error
      assert_empty server.calls

      code, output, error = run_cli(
        ["fulfillment-reports", "upload", "20", "21", "--file=photo.jpg"],
        signed_out_env(server),
      )

      assert_equal 2, code
      assert_empty output
      assert_match "fulfillment-reports upload takes one argument", error
      assert_empty server.calls
    end
  end

  def test_upload_refuses_an_id_that_is_not_a_positive_number_before_the_api_call
    with_server do |server|
      with_temp_file("photo.jpg") do |path|
        ["0", "-1", "abc", "1.5"].each do |id|
          code, output, error = run_cli(
            ["fulfillment-reports", "upload", "--file=#{path}", "--", id],
            signed_out_env(server),
          )

          assert_equal 2, code, id
          assert_empty output, id
          assert_equal "drarctl: fulfillment-reports upload id needs a positive number\n", error, id
          assert_empty server.calls, id
        end
      end
    end
  end

  def test_upload_needs_file_before_the_api_call
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-reports", "upload", "20"],
        signed_out_env(server),
      )

      assert_equal 2, code
      assert_empty output
      assert_equal "drarctl: fulfillment-reports upload needs --file\n", error
      assert_empty server.calls

      code, output, error = run_cli(
        ["fulfillment-reports", "upload", "20", "--file="],
        signed_out_env(server),
      )

      assert_equal 2, code
      assert_empty output
      assert_equal "drarctl: --file needs a value\n", error
      assert_empty server.calls
    end
  end

  def test_upload_refuses_a_missing_or_unreadable_file_before_the_api_call
    with_server do |server|
      missing = File.join(Dir.tempdir, "drarctl-report-missing-#{Process.pid}-#{Random::Secure.hex(8)}.jpg")
      code, output, error = run_cli(
        ["fulfillment-reports", "upload", "20", "--file=#{missing}"],
        signed_out_env(server),
      )

      assert_equal 2, code
      assert_empty output
      assert_match /readable file/i, error
      assert_empty server.calls

      with_temp_directory do |directory|
        path = File.join(directory, "folder.jpg")
        Dir.mkdir_p(path)
        code, output, error = run_cli(
          ["fulfillment-reports", "upload", "20", "--file=#{path}"],
          signed_out_env(server),
        )

        assert_equal 2, code
        assert_empty output
        assert_match /readable file/i, error
        assert_empty server.calls
      end
    end
  end

  def test_upload_refuses_an_empty_file_before_the_api_call
    with_server do |server|
      with_temp_file("empty.jpg", "") do |path|
        code, output, error = run_cli(
          ["fulfillment-reports", "upload", "20", "--file=#{path}"],
          signed_out_env(server),
        )

        assert_equal 2, code
        assert_empty output
        assert_match /empty/i, error
        assert_empty server.calls
      end
    end
  end

  def test_upload_refuses_an_unsupported_file_type_before_the_api_call
    with_server do |server|
      {"photo.txt", "document.pdf"}.each do |filename|
        with_temp_file(filename, "image-bytes") do |path|
          code, output, error = run_cli(
            ["fulfillment-reports", "upload", "20", "--file=#{path}"],
            signed_out_env(server),
          )

          assert_equal 2, code, filename
          assert_empty output, filename
          assert_match /unsupported file type/i, error, filename
          assert_empty server.calls, filename
        end
      end
    end
  end

  def test_upload_refuses_non_image_media_before_the_api_call
    with_server do |server|
      {"clip.mp4", "clip.webm", "clip.weba"}.each do |filename|
        with_temp_file(filename, "media-bytes") do |path|
          code, output, error = run_cli(
            ["fulfillment-reports", "upload", "20", "--file=#{path}"],
            signed_out_env(server),
          )

          assert_equal 2, code, filename
          assert_empty output, filename
          assert_match /image|unsupported/i, error, filename
          assert_empty server.calls, filename
        end
      end
    end
  end

  def test_upload_refuses_a_file_of_100_mb_before_the_api_call
    with_server do |server|
      [100_u64 * 1024_u64 * 1024_u64, 100_u64 * 1024_u64 * 1024_u64 + 1_u64].each do |size|
        with_sparse_file("huge.jpg", size) do |path|
          code, output, error = run_cli(
            ["fulfillment-reports", "upload", "20", "--file=#{path}"],
            signed_out_env(server),
          )

          assert_equal 2, code, size.to_s
          assert_empty output, size.to_s
          assert_includes error, "100 MB", size.to_s
          assert_empty server.calls, size.to_s
        end
      end
    end
  end

  def test_upload_uploads_a_report_image_and_writes_the_record_in_text
    with_server do |server|
      with_temp_file("photo.jpg", "image-bytes") do |path|
        code, output, error = run_cli(
          ["fulfillment-reports", "upload", "20", "--file=#{path}"],
          api_env(server),
        )

        assert_equal 0, code
        assert_empty error
        assert_equal 1, server.calls.size
        call = server.calls.last
        assert_equal "POST", call.method
        assert_equal "/api/attachments", call.path
        assert_equal "Bearer #{server.access_token}", call.headers["Authorization"]?
        content_type = call.headers["Content-Type"]?
        refute_nil content_type
        assert content_type.not_nil!.starts_with?("multipart/form-data; boundary=")

        parts = multipart_parts(call.body.not_nil!, content_type.not_nil!)
        fields = multipart_fields(parts)
        assert_equal "FulfillmentReport", fields["record_type"]
        assert_equal "20", fields["record_id"]
        assert_equal "images", fields["name"]
        file = multipart_file_part(parts)
        assert_includes file[:headers]["content-disposition"].not_nil!, %(filename="photo.jpg")
        assert_equal "image/jpeg", file[:headers]["content-type"]
        assert_equal "image-bytes", file[:body]

        stored = server.attachment_records.last
        assert_equal 1, stored["id"].as_i
        assert_equal "photo.jpg", stored["filename"].as_s
        assert_equal "image/jpeg", stored["content_type"].as_s
        assert_equal 11, stored["byte_size"].as_i
        images = server.fulfillment_report_records.first["images"].as_a
        assert_equal 1, images.size
        assert_equal 1, images.first["id"].as_i

        lines = output.chomp.split("\n")
        keys = stored.as_h.keys
        assert_equal keys, lines.map(&.split(/\s+/, 2).first)
        width = keys.max_of(&.size)
        values = {} of String => String
        lines.each do |line|
          pair = line.split(/\s+/, 2)
          key = pair[0]
          value = pair[1]? || ""
          assert_equal "#{key.ljust(width)}  #{value}", line
          values[key] = value
        end
        ["id", "filename", "content_type", "byte_size", "url", "thumb_url", "medium_url", "landing_url", "big_landing_url", "created_at"].each do |key|
          assert_includes keys, key
        end
        refute_includes keys, "download_url"
        assert_equal "1", values["id"]
        assert_equal "photo.jpg", values["filename"]
        assert_equal "image/jpeg", values["content_type"]
        assert_equal "11", values["byte_size"]
        assert_equal stored["url"].as_s, values["url"]
        refute_empty values["thumb_url"]
        refute_empty values["medium_url"]
        refute_empty values["landing_url"]
        refute_empty values["big_landing_url"]
        assert_equal stored["created_at"].as_s, values["created_at"]
      end
    end
  end

  def test_upload_in_json_is_one_object_with_the_attachment_fields
    with_server do |server|
      with_temp_file("photo.jpg", "image-bytes") do |path|
        code, output, error = run_cli(
          ["fulfillment-reports", "upload", "20", "--file=#{path}", "--format=json"],
          api_env(server),
        )

        assert_equal 0, code
        assert_empty error
        stored = server.attachment_records.last
        parsed = JSON.parse(output)
        assert_equal stored.as_h.keys, parsed.as_h.keys
        assert_equal "1", parsed["id"].as_s
        assert_equal "photo.jpg", parsed["filename"].as_s
        assert_equal "image/jpeg", parsed["content_type"].as_s
        assert_equal "11", parsed["byte_size"].as_s
        assert_equal stored["url"].as_s, parsed["url"].as_s
        ["thumb_url", "medium_url", "landing_url", "big_landing_url"].each do |key|
          refute_empty parsed[key].as_s, key
        end
        refute parsed.as_h.has_key?("download_url")
        assert_equal stored["created_at"].as_s, parsed["created_at"].as_s
      end
    end
  end

  def test_upload_in_markdown_is_a_table_of_the_attachment_fields
    with_server do |server|
      with_temp_file("photo.jpg", "image-bytes") do |path|
        code, output, error = run_cli(
          ["fulfillment-reports", "upload", "20", "--file=#{path}", "--format=markdown"],
          api_env(server),
        )

        assert_equal 0, code
        assert_empty error
        stored = server.attachment_records.last
        keys = stored.as_h.keys
        lines = output.chomp.split("\n")
        assert_equal 3, lines.size
        assert_equal keys, markdown_cells(lines[0])
        markdown_cells(lines[1]).each { |cell| assert_match /^-+$/, cell }
        row = markdown_cells(lines[2])
        {
          "id"              => "1",
          "filename"        => "photo.jpg",
          "content_type"    => "image/jpeg",
          "byte_size"       => "11",
          "url"             => stored["url"].as_s,
          "thumb_url"       => stored["thumb_url"].as_s,
          "medium_url"      => stored["medium_url"].as_s,
          "landing_url"     => stored["landing_url"].as_s,
          "big_landing_url" => stored["big_landing_url"].as_s,
          "created_at"      => stored["created_at"].as_s,
        }.each do |key, value|
          assert_equal value, row[keys.index(key).not_nil!], key
        end
        refute_includes keys, "download_url"
      end
    end
  end

  def test_upload_of_an_unknown_fulfillment_report_is_a_failure
    with_server do |server|
      with_temp_file("photo.jpg") do |path|
        code, output, error = run_cli(
          ["fulfillment-reports", "upload", "999", "--file=#{path}"],
          api_env(server),
        )

        assert_equal 1, code
        assert_empty output
        assert_match "Not Found", error
        assert_equal 1, server.calls.size
        assert_equal "POST", server.calls.last.method
        assert_equal "/api/attachments", server.calls.last.path
        assert_empty server.attachment_records
      end
    end
  end

  def test_upload_maps_an_images_server_error_to_the_file_flag
    with_temp_file("photo.jpg", "image-bytes") do |path|
      body = <<-JSON
        {"success":false,"error":{"fields":{"images":[{"code":"content_type_invalid","message":"is not an accepted file type"}]}}}
        JSON
      with_json_stub(body, HTTP::Status::UNPROCESSABLE_ENTITY) do |url|
        env = {"DRAR_API_URL" => url, "DRAR_ACCESS_TOKEN" => "some-token"}
        code, output, error = run_cli(
          ["fulfillment-reports", "upload", "20", "--file=#{path}"],
          env,
        )

        assert_equal 1, code
        assert_empty output
        assert_equal(
          "drarctl: fulfillment-reports upload: the server rejected these values\n" \
          "* --file=#{path} (images): is not an accepted file type\n",
          error,
        )
      end
    end
  end

  def test_upload_maps_a_base_server_error_to_the_file_flag
    with_temp_file("photo.jpg", "image-bytes") do |path|
      body = <<-JSON
        {"success":false,"error":{"fields":{"base":[{"code":"no_file","message":"No file provided"}]}}}
        JSON
      with_json_stub(body, HTTP::Status::UNPROCESSABLE_ENTITY) do |url|
        env = {"DRAR_API_URL" => url, "DRAR_ACCESS_TOKEN" => "some-token"}
        code, output, error = run_cli(
          ["fulfillment-reports", "upload", "20", "--file=#{path}"],
          env,
        )

        assert_equal 1, code
        assert_empty output
        assert_equal(
          "drarctl: fulfillment-reports upload: the server rejected these values\n" \
          "* --file=#{path} (base): No file provided\n",
          error,
        )
      end
    end
  end

  def test_upload_without_credentials_exits_four
    with_server do |server|
      with_temp_file("photo.jpg") do |path|
        code, output, error = run_cli(
          ["fulfillment-reports", "upload", "20", "--file=#{path}"],
          signed_out_env(server),
        )

        assert_equal 4, code
        assert_empty output
        assert_match "not signed in", error
        assert_empty server.calls
      end
    end
  end

  def test_upload_with_a_refused_token_exits_four
    with_server do |server|
      with_temp_file("photo.jpg") do |path|
        code, output, error = run_cli(
          ["fulfillment-reports", "upload", "20", "--file=#{path}"],
          api_env(server, "not-the-token"),
        )

        assert_equal 4, code
        assert_empty output
        assert_match "refused the credentials", error
        assert_includes error, server.api_url
      end
    end
  end

  def test_remove_needs_one_argument_and_takes_one_argument
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-reports", "remove"],
        signed_out_env(server),
      )

      assert_equal 2, code
      assert_empty output
      assert_match "fulfillment-reports remove needs one argument", error
      assert_empty server.calls

      code, output, error = run_cli(
        ["fulfillment-reports", "remove", "31", "32"],
        signed_out_env(server),
      )

      assert_equal 2, code
      assert_empty output
      assert_match "fulfillment-reports remove takes one argument", error
      assert_empty server.calls
    end
  end

  def test_remove_refuses_an_id_that_is_not_a_positive_number_before_the_api_call
    with_server do |server|
      ["0", "-1", "abc", "1.5"].each do |id|
        code, output, error = run_cli(
          ["fulfillment-reports", "remove", "--", id],
          api_env(server),
        )

        assert_equal 2, code, id
        assert_empty output, id
        assert_equal "drarctl: fulfillment-reports remove id needs a positive number\n", error, id
        assert_empty server.calls, id
      end
    end
  end

  def test_remove_deletes_the_attachment_and_writes_the_id_in_text
    with_server do |server|
      seed_report_attachment(server, 31)

      code, output, error = run_cli(["fulfillment-reports", "remove", "31"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "id  31\n", output
      assert_equal 1, server.calls.size
      call = server.calls.last
      assert_equal "DELETE", call.method
      assert_equal "/api/attachments/31", call.path
      assert_equal "Bearer #{server.access_token}", call.headers["Authorization"]?
      assert_empty server.attachment_records
      assert_empty server.fulfillment_report_records.first["images"].as_a
    end
  end

  def test_remove_in_json_is_one_object_with_the_id
    with_server do |server|
      seed_report_attachment(server, 31)

      code, output, error = run_cli(
        ["fulfillment-reports", "remove", "31", "--format=json"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      parsed = JSON.parse(output)
      assert_equal ["id"], parsed.as_h.keys
      assert_equal "31", parsed["id"].as_s
    end
  end

  def test_remove_in_markdown_is_a_table_with_the_id
    with_server do |server|
      seed_report_attachment(server, 31)

      code, output, error = run_cli(
        ["fulfillment-reports", "remove", "31", "--format=markdown"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal "| id  |\n| --- |\n| 31  |\n", output
    end
  end

  def test_remove_of_an_unknown_attachment_is_a_failure
    with_server do |server|
      code, output, error = run_cli(["fulfillment-reports", "remove", "999"], api_env(server))

      assert_equal 1, code
      assert_empty output
      assert_match "Not Found", error
      assert_equal 1, server.calls.size
      assert_equal "DELETE", server.calls.last.method
      assert_equal "/api/attachments/999", server.calls.last.path
    end
  end

  def test_remove_without_credentials_exits_four
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-reports", "remove", "31"],
        signed_out_env(server),
      )

      assert_equal 4, code
      assert_empty output
      assert_match "not signed in", error
      assert_empty server.calls
    end
  end

  def test_remove_with_a_refused_token_exits_four
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-reports", "remove", "31"],
        api_env(server, "not-the-token"),
      )

      assert_equal 4, code
      assert_empty output
      assert_match "refused the credentials", error
      assert_includes error, server.api_url
    end
  end
end
