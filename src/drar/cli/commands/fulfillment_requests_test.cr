require "file_utils"
require "http/server"
require "json"
require "minitest/autorun"
require "random/secure"
require "socket"
require "uri"

require "../../cli"
require "../test_helper"

# :nodoc:
class CLICommandsFulfillmentRequestsTest < Minitest::Test
  include Drar::CLI::TestHelper

  RESET  = "\e[0m"
  KEY    = "\e[1;34m"
  ACCENT = "\e[1;36m"

  def no_env : Hash(String, String)
    Hash(String, String).new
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

  # One report decoded from the nested `fulfillment_reports` text section: its
  # scalar fields, nested tracking entry objects, and the absolute value column
  # of each key-value line so alignment can be checked per nesting level.
  alias FulfillmentReportTextSection = NamedTuple(
    fields: Hash(String, String),
    tracking: Array(Hash(String, String)),
    columns: Array(Int32),
    tracking_columns: Array(Int32),
  )

  private def parse_fulfillment_reports_text(lines : Array(String)) : Array(FulfillmentReportTextSection)
    FulfillmentReportTextParser.new.parse(lines)
  end

  # Walks the indented report lines, keeping the report and tracking-entry
  # objects they belong to.
  # :nodoc:
  private class FulfillmentReportTextParser
    getter reports : Array(FulfillmentReportTextSection) = [] of FulfillmentReportTextSection
    @current : FulfillmentReportTextSection? = nil
    @in_tracking = false
    @tracking : Hash(String, String)? = nil

    def parse(lines : Array(String)) : Array(FulfillmentReportTextSection)
      lines.each { |line| consume(line) }
      @reports
    end

    private def consume(line : String) : Nil
      indent = line.size - line.lstrip.size

      if line.starts_with?("  - ")
        start_report(line)
      elsif line == "    tracking_entries"
        @in_tracking = true
        @tracking = nil
      elsif @in_tracking && indent > 4
        consume_tracking_line(line)
      elsif indent <= 4
        leave_tracking
        add_report_line(line)
      elsif @tracking
        add_tracking_line(line)
      end
    end

    private def start_report(line : String) : Nil
      @current = {
        fields:           {} of String => String,
        tracking:         [] of Hash(String, String),
        columns:          [] of Int32,
        tracking_columns: [] of Int32,
      }
      @reports << @current.not_nil!
      leave_tracking
      add_report_line(line)
    end

    private def leave_tracking : Nil
      @in_tracking = false
      @tracking = nil
    end

    private def consume_tracking_line(line : String) : Nil
      if line.lstrip.starts_with?("- ")
        @tracking = {} of String => String
        @current.not_nil![:tracking] << @tracking.not_nil!
      end
      add_tracking_line(line) if @tracking
    end

    private def add_report_line(line : String) : Nil
      entry = parse_line(line)
      return unless entry

      @current.not_nil![:fields][entry[:key]] = entry[:value]
      @current.not_nil![:columns] << entry[:column]
    end

    private def add_tracking_line(line : String) : Nil
      entry = parse_line(line)
      return unless entry

      @tracking.not_nil![entry[:key]] = entry[:value]
      @current.not_nil![:tracking_columns] << entry[:column]
    end

    private def parse_line(line : String) : NamedTuple(key: String, value: String, column: Int32)?
      match = /\A( *)(- )?(\S+)(\s+)(.*)\z/.match(line)
      return unless match

      key = match[3]
      value = match[5]
      column = match[1].size + (match[2]?.try(&.size) || 0) + key.size + match[4].size
      {key: key, value: value, column: column}
    end
  end

  # Splits one Markdown table line into its trimmed cell values.
  private def markdown_table_cells(line : String) : Array(String)
    line[1, line.size - 2].split('|').map(&.strip)
  end

  private def assert_no_fulfillment_reports_output(output : String, output_format : String, label : String) : Nil
    refute_includes output, "fulfillment_reports", label
    case output_format
    when "text"
      refute output.lines.any? { |line| line.strip == "-" }, label
    when "json"
      refute JSON.parse(output).as_h.has_key?("fulfillment_reports"), label
    when "markdown"
      refute_includes markdown_table_cells(output.chomp.split("\n").first), "fulfillment_reports", label
      refute_includes output, "## fulfillment_reports", label
    end
  end

  # The two curator contacts from the production request payload sample.
  private def curators_contact_info_json : String
    %q([{"nickname":"Вольнов","telegram":"volnov","whatsapp_pressmen":"+380 93 933 5924","signal_pressman":"drukarmy.01","avatar_url":"https://www.gravatar.com/avatar/e3eae15a6e566fcf1f954da9eaa2acf40f0efa69a18ef497dce69b3fcefec90f?d=mp&r=g&s=50"},{"nickname":"Axon","telegram":"hmbvb","whatsapp_pressmen":"+38 093 494 43 62","signal_pressman":"","avatar_url":"https://www.gravatar.com/avatar/cdca9c28c426877a4c0d158f011996528949c385e9c7a620faaee2722d4802d4?d=mp&r=g&s=50"}])
  end

  # The product contact fallbacks from the production request payload sample.
  private def pressman_product_json : String
    %q({"name_uk":"Patch","contacts_for_pressman":"<div class=\"trix-content\">\n  <div>Telegram: @megazvezd</div>\n</div>\n","curator_contacts":["0979049727"]})
  end

  private def sample_fulfillment_request_json : String
    %({"id": 1, "contact": "tg:@volnov", "curators_contact_info": #{curators_contact_info_json}, "product": #{pressman_product_json}})
  end

  private def stl_print_specs_json : String
    %q([{"id": 201, "name": "Spec A", "quantity": 2, "stl_filename": "model-a.stl", "stl_file_url": "https://example.org/model-a.stl"}, {"id": 202, "name": "Plain Spec", "quantity": 1}, {"id": 203, "name": "Spec B", "quantity": 3, "stl_filename": "model-b.stl", "stl_file_url": "https://example.org/model-b.stl"}])
  end

  private def sample_tracking_entries_json : String
    %q([{"provider":"np","number":"20450000000001","note":"first","url":"https://track.example/1","status":"in_transit","created_at":"2026-12-23T16:00:00Z"},{"provider":"ukrposhta","number":"UA123456","note":"second","url":"https://track.example/2","status":"delivered","created_at":"2026-12-24T10:00:00Z"}])
  end

  private def sample_fulfillment_report_json(ttn : String? = nil) : String
    ttn_field = ttn ? %("ttn": #{ttn.to_json}, ) : ""
    %({"id": 729031, "code": "DA261223150735449", "created_at": "2026-12-23T15:07:35Z", "shipping_method": "np", "quantity_sent": 1, "weight": 23.12, "product_print_weight": 23.12, #{ttn_field}"ttn_status": "registered", "quality": "perfect", "quality_notes": null, "fulfillment_request_comment": "Please pack carefully", "images_count": 2, "tracking_entries": #{sample_tracking_entries_json}})
  end

  private def sample_fulfillment_reports_json(ttn : String? = nil) : String
    %([#{sample_fulfillment_report_json(ttn)}])
  end

  private def seed_fulfillment_request_with_request(
    server : Drar::Fake::Server,
    id : Int32,
    request_json : String,
    extra_json : String = "",
    state : String = "approved",
  ) : Nil
    extra = extra_json.empty? ? "" : ", #{extra_json}"
    server.fulfillment_request_records.clear
    server.fulfillment_request_records << JSON.parse(
      %({"id": #{id}, "state": "#{state}", "request": #{request_json}#{extra}, "reserved": 4, "printed": 2, "shipped": 1, "created_at": "2026-11-30T10:00:00Z", "updated_at": "2026-11-30T10:00:00Z"}),
    )
  end

  private def seed_cancelable_fulfillment_request(
    server : Drar::Fake::Server,
    state : String = "accepted",
  ) : Nil
    server.fulfillment_request_records.clear
    server.fulfillment_request_records << JSON.parse(
      %({"id": 10, "state": "#{state}", "request": {"id": 1, "product": {"name_uk": "Tourniquet"}, "product_variant": {"sku": "MEGA", "slug": "Standard", "options": [{"variant": "Type", "variant_uk": "Тип", "variant_en": "Type", "value": "Standard", "value_uk": "Стандарт", "value_en": "Standard"}]}}, "archived": true, "reserved": 4, "printed": 2, "shipped": 1, "created_at": "2026-11-30T10:00:00Z", "updated_at": "2026-11-30T10:00:00Z"}),
    )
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

  def test_list_in_color_styles_reference_cells
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-requests", "list", "--color"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_includes output, "#{ACCENT}10#{RESET}  approved"
      assert_includes output, "#{ACCENT}1#{RESET}        #{ACCENT}Tourniquet#{RESET}"
    end
  end

  def test_list_plain_output_has_no_ansi_escapes
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-requests", "list", "--no-color"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      refute_includes output, "\e["
      assert_includes output, "REQUEST  PRODUCT"
    end
  end

  def test_list_asks_for_the_first_page_with_a_limit
    with_server do |server|
      code, _output, _error = run_cli(
        ["fulfillment-requests", "list", "--limit=5"],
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

  def test_list_request_id_filter_accepts_an_id_larger_than_int32
    with_server do |server|
      code, _output, error = run_cli(
        ["fulfillment-requests", "list", "--request-id=2147483648"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal "2147483648", last_query(server)["request_id"]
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

  # Appends one fulfillment request to the fake API, in the given order.
  private def seed_fulfillment_request(
    server : Drar::Fake::Server,
    id : Int32,
    state : String = "approved",
    request : Int32 = 1,
    reserved : Int32 = 0,
    printed : Int32 = 0,
    shipped : Int32 = 0,
    created_at : String = "2026-01-01T00:00:00Z",
  ) : Nil
    server.fulfillment_request_records << JSON.parse(
      %({"id": #{id}, "state": "#{state}", "request": {"id": #{request}, "product": {"name_uk": "Tourniquet"}}, "reserved": #{reserved}, "printed": #{printed}, "shipped": #{shipped}, "created_at": "#{created_at}", "updated_at": "#{created_at}"}),
    )
  end

  # The ids of a `--format=json` list, in the order it printed them.
  private def listed_ids(output : String) : Array(String)
    JSON.parse(output).as_a.map(&.["id"].as_s)
  end

  # The decoded query of the last API call.
  private def last_query(server : Drar::Fake::Server) : Hash(String, String)
    URI::Params.parse(server.calls.last.query || "").to_h
  end

  def test_list_forwards_each_sort_field_under_its_api_name
    {
      "id"         => "id",
      "-id"        => "-id",
      "reserved"   => "reserved_quantity",
      "request"    => "request_id",
      "printed"    => "fullfilled_quantity",
      "shipped"    => "total_shipped",
      "state"      => "state",
      "created_at" => "created_at",
    }.each do |flag, expected|
      with_server do |server|
        code, _output, error = run_cli(["fulfillment-requests", "list", "--sort=#{flag}"], api_env(server))

        assert_equal 0, code, flag
        assert_empty error, flag
        params = last_query(server)
        assert_equal expected, params["sort"], flag
        assert_equal "1", params["page"], flag
      end
    end
  end

  def test_list_sorts_by_id_ascending_and_descending_locally
    with_server do |server|
      server.fulfillment_request_records.clear
      [3, 1, 2].each { |id| seed_fulfillment_request(server, id) }

      code, output, error = run_cli(
        ["fulfillment-requests", "list", "--sort=id", "--format=json"],
        api_env(server),
      )
      assert_equal 0, code
      assert_empty error
      assert_equal ["1", "2", "3"], listed_ids(output)

      code, output, error = run_cli(
        ["fulfillment-requests", "list", "--sort=-id", "--format=json"],
        api_env(server),
      )
      assert_equal 0, code
      assert_empty error
      assert_equal ["3", "2", "1"], listed_ids(output)
    end
  end

  def test_list_sorts_by_state_and_created_at_in_both_directions
    with_server do |server|
      server.fulfillment_request_records.clear
      seed_fulfillment_request(server, 1, state: "pending", created_at: "2026-01-02T00:00:00Z")
      seed_fulfillment_request(server, 2, state: "approved", created_at: "2026-01-03T00:00:00Z")
      seed_fulfillment_request(server, 3, state: "archived", created_at: "2026-01-01T00:00:00Z")

      {
        "--sort=state"       => ["2", "3", "1"],
        "--sort=-state"      => ["1", "3", "2"],
        "--sort=created_at"  => ["3", "1", "2"],
        "--sort=-created_at" => ["2", "1", "3"],
      }.each do |flag, expected|
        code, output, error = run_cli(
          ["fulfillment-requests", "list", flag, "--format=json"],
          api_env(server),
        )

        assert_equal 0, code, flag
        assert_empty error, flag
        assert_equal expected, listed_ids(output), flag
      end
    end
  end

  def test_list_sorts_by_several_keys_with_the_leftmost_most_significant
    with_server do |server|
      server.fulfillment_request_records.clear
      seed_fulfillment_request(server, 5, state: "approved")
      seed_fulfillment_request(server, 2, state: "approved")
      seed_fulfillment_request(server, 9, state: "archived")
      seed_fulfillment_request(server, 1, state: "pending")
      seed_fulfillment_request(server, 7, state: "approved")

      {
        "--sort=state,-id" => ["7", "5", "2", "9", "1"],
        "--sort=-state,id" => ["1", "9", "2", "5", "7"],
      }.each do |flag, expected|
        code, output, error = run_cli(
          ["fulfillment-requests", "list", flag, "--format=json"],
          api_env(server),
        )

        assert_equal 0, code, flag
        assert_empty error, flag
        assert_equal expected, listed_ids(output), flag
      end
    end
  end

  def test_list_sorts_locally_by_api_field_aliases
    with_server do |server|
      server.fulfillment_request_records.clear
      seed_fulfillment_request(server, 1, request: 30, reserved: 20, printed: 30, shipped: 10)
      seed_fulfillment_request(server, 2, request: 10, reserved: 30, printed: 20, shipped: 30)
      seed_fulfillment_request(server, 3, request: 20, reserved: 10, printed: 10, shipped: 20)

      {
        "request_id"          => ["2", "3", "1"],
        "reserved_quantity"   => ["3", "1", "2"],
        "fullfilled_quantity" => ["3", "2", "1"],
        "total_shipped"       => ["1", "3", "2"],
      }.each do |field, expected|
        code, output, error = run_cli(
          ["fulfillment-requests", "list", "--sort=#{field}", "--format=json"],
          api_env(server),
        )

        assert_equal 0, code, field
        assert_empty error, field
        assert_equal expected, listed_ids(output), field
      end
    end
  end

  def test_list_with_sort_reads_every_page_before_applying_the_limit
    with_server do |server|
      server.fulfillment_request_records.clear
      order = [50, 51, 52, 53, 54] + ((1..101).to_a - [50, 51, 52, 53, 54])
      order.each { |id| seed_fulfillment_request(server, id) }

      {
        "--sort=id"  => ["1", "2", "3", "4", "5"],
        "--sort=-id" => ["101", "100", "99", "98", "97"],
      }.each do |flag, expected|
        server.calls.clear
        code, output, error = run_cli(
          ["fulfillment-requests", "list", flag, "--limit=5", "--format=json"],
          api_env(server),
        )

        assert_equal 0, code, flag
        assert_empty error, flag
        assert_equal expected, listed_ids(output), flag

        pages = server.calls.map { |call| URI::Params.parse(call.query || "")["page"].to_i }
        per_page = URI::Params.parse(server.calls.first.query || "")["per_page"].to_i
        total_pages = (101 + per_page - 1) // per_page
        assert_equal (1..total_pages).to_a, pages.first(total_pages), flag
        assert pages.size >= total_pages, flag
      end
    end
  end

  def test_get_help_names_the_resource_the_action_and_the_argument
    code, output, error = run_cli(["fulfillment-requests", "get", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "Usage: drarctl fulfillment-requests get <id> [flags]"
    assert_includes output, "Get one fulfillment request"
  end

  def test_get_writes_curated_fields_of_one_fulfillment_request
    with_server do |server|
      code, output, error = run_cli(["fulfillment-requests", "get", "10"], api_env(server))

      flat = <<-TEXT
        id          10
        state       approved
        request     1
        product     Tourniquet
        variant     MEGA (Тип: Стандарт)
        options     Тип: Стандарт
        reserved    4
        printed     2
        shipped     1
        created_at  2026-11-30T10:00:00Z
        updated_at  2026-11-30T10:00:00Z
        TEXT

      assert_equal 0, code
      assert_empty error
      assert_equal flat.lines, output.lines.first(flat.lines.size)
      assert_equal "fulfillment_reports", output.lines[flat.lines.size]

      body = section(output, "fulfillment_reports")
      refute_nil body, "missing fulfillment_reports section:\n#{output}"
      reports = parse_fulfillment_reports_text(body.not_nil!)
      assert_equal 1, reports.size
      assert_equal "20", reports.first[:fields]["id"]
      assert_equal "2", reports.first[:fields]["quantity_sent"]
      assert_equal "20450000000000", reports.first[:fields]["ttn"]
      assert_equal "np", reports.first[:fields]["shipping_method"]
      assert_equal "2026-11-30T12:00:00Z", reports.first[:fields]["created_at"]
      refute body.not_nil!.any? { |line| %w[request fulfillment_request].includes?(line.strip) }
      refute body.not_nil!.any?(&.matches?(/\A\s+id\s+10\z/))
      assert_equal ["  passed"], section(output, "quality_check")
      report_index = output.index("\nfulfillment_reports\n")
      quality_index = output.index("\nquality_check\n")
      refute_nil report_index
      refute_nil quality_index
      assert report_index.not_nil! < quality_index.not_nil!
      refute_includes output, "quality_check_passed"

      assert_equal "/api/fulfillment_requests/10", server.calls.first.path
      report_call = server.calls.find { |call| call.path == "/api/fulfillment_reports" }
      refute_nil report_call
      assert_equal "10", URI::Params.parse(report_call.not_nil!.query || "")["fulfillment_request_id"]
    end
  end

  def test_get_in_color_styles_reference_fields
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-requests", "get", "10", "--color"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_includes output, "#{KEY}id#{RESET}          #{ACCENT}10#{RESET}"
      assert_includes output, "#{KEY}request#{RESET}     #{ACCENT}1#{RESET}"
      assert_includes output, "#{KEY}product#{RESET}     #{ACCENT}Tourniquet#{RESET}"
      plain = output.gsub(/\e\[[0-9;]*m/, "")
      assert_equal ["  passed"], section(plain, "quality_check")
      refute_includes plain, "quality_check_passed"
    end
  end

  def test_get_plain_output_has_no_ansi_escapes
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-requests", "get", "10", "--no-color"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      refute_includes output, "\e["
      assert_includes output, "request     1"
      assert_includes output, "product     Tourniquet"
      assert_equal ["  passed"], section(output, "quality_check")
      refute_includes output, "quality_check_passed"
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
        "id"                   => "10",
        "state"                => "approved",
        "request"              => "1",
        "product"              => "Tourniquet",
        "variant"              => "MEGA (Тип: Стандарт)",
        "options"              => "Тип: Стандарт",
        "reserved"             => "4",
        "printed"              => "2",
        "shipped"              => "1",
        "created_at"           => "2026-11-30T10:00:00Z",
        "updated_at"           => "2026-11-30T10:00:00Z",
        "fulfillment_reports"  => [] of String,
        "quality_check_passed" => "true",
      }

      assert_equal 0, code
      assert_empty error
      assert_equal expected.keys, parsed.as_h.keys
      expected.each do |name, value|
        next if name == "fulfillment_reports"

        assert_equal value, parsed[name].as_s
      end
      report_entries = parsed["fulfillment_reports"].as_a
      assert_equal 1, report_entries.size
      assert_instance_of String, report_entries.first.raw
      report = JSON.parse(report_entries.first.as_s)
      assert_equal 20, report["id"].as_i
      assert_equal "20450000000000", report["ttn"].as_s
      refute report.as_h.has_key?("fulfillment_request")
      refute report.as_h.has_key?("request")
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
      headings = markdown_table_cells(lines[0])
      cells = markdown_table_cells(lines[2])
      assert_equal %w[
        id state request product variant options reserved printed shipped
        created_at updated_at fulfillment_reports quality_check_passed
      ], headings
      fields = headings.zip(cells).to_h
      assert_equal "10", fields["id"]
      assert_equal "approved", fields["state"]
      assert_equal "1", fields["request"]
      assert_equal "Tourniquet", fields["product"]
      assert_equal "MEGA (Тип: Стандарт)", fields["variant"]
      assert_equal "Тип: Стандарт", fields["options"]
      assert_equal "4", fields["reserved"]
      assert_equal "2", fields["printed"]
      assert_equal "1", fields["shipped"]
      assert_equal "2026-11-30T10:00:00Z", fields["created_at"]
      assert_equal "2026-11-30T10:00:00Z", fields["updated_at"]
      assert_equal "true", fields["quality_check_passed"]
      summary = fields["fulfillment_reports"]
      refute_includes summary, "{"
      refute_includes summary, "["
      refute_includes summary, %("id":)
      assert_includes summary, "20"
      assert_includes summary, "20450000000000"

      heading_index = lines.index("## fulfillment_reports")
      refute_nil heading_index, "missing markdown fulfillment_reports section:\n#{output}"
      section_lines = lines[(heading_index.not_nil! + 1)..]
      table_lines = section_lines.select(&.starts_with?("|"))
      refute_empty table_lines, "missing report table:\n#{output}"
      report_headings = markdown_table_cells(table_lines[0])
      assert_includes report_headings, "id"
      assert_includes report_headings, "ttn"
      assert_equal 3, table_lines.size
      assert_includes table_lines[2], "20"
      assert_includes table_lines[2], "20450000000000"
      refute_includes output, %({"id":)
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

  def test_get_text_appends_the_curators_contact_info_section_after_the_flat_fields
    with_server do |server|
      seed_fulfillment_request_with_request(server, 970, sample_fulfillment_request_json)

      code, output, error = run_cli(["fulfillment-requests", "get", "970"], api_env(server))

      assert_equal 0, code
      assert_empty error
      lines = output.lines
      curator_index = lines.index("curator")
      refute_nil curator_index, "missing curator section:\n#{output}"
      flat_lines = lines[0...curator_index.not_nil!].reject(&.empty?)
      assert_equal %w[id state request product reserved printed shipped created_at updated_at], flat_lines.map(&.split(/\s+/, 2).first)
      assert_equal "id          970", flat_lines[0]
      assert_equal "state       approved", flat_lines[1]
      assert_equal "request     1", flat_lines[2]
      assert_equal "product     Patch", flat_lines[3]
      assert_equal "reserved    4", flat_lines[4]
      assert_equal "printed     2", flat_lines[5]
      assert_equal "shipped     1", flat_lines[6]
      assert_equal "created_at  2026-11-30T10:00:00Z", flat_lines[7]
      assert_equal "updated_at  2026-11-30T10:00:00Z", flat_lines[8]

      body = section(output, "curator")
      refute_nil body
      curator_lines = body.not_nil!
      assert_equal 2, curator_lines.count(&.strip.starts_with?("- nickname"))
      assert_equal %w[
        nickname telegram whatsapp_pressmen signal_pressman avatar_url
        nickname telegram whatsapp_pressmen avatar_url
      ], curator_lines.map(&.strip.lchop("- ").split(/\s+/, 2).first)
      assert curator_lines.any? { |line| line.includes?("nickname") && line.includes?("Вольнов") }
      assert curator_lines.any? { |line| line.includes?("telegram") && line.includes?("volnov") }
      assert curator_lines.any? { |line| line.includes?("whatsapp_pressmen") && line.includes?("+380 93 933 5924") }
      assert curator_lines.any? { |line| line.includes?("signal_pressman") && line.includes?("drukarmy.01") }
      assert curator_lines.any? { |line| line.includes?("avatar_url") && line.includes?("https://www.gravatar.com/avatar/e3eae15a6e566fcf1f954da9eaa2acf40f0efa69a18ef497dce69b3fcefec90f?d=mp&r=g&s=50") }
      assert curator_lines.any? { |line| line.includes?("nickname") && line.includes?("Axon") }
      assert curator_lines.any? { |line| line.includes?("telegram") && line.includes?("hmbvb") }
      assert curator_lines.any? { |line| line.includes?("whatsapp_pressmen") && line.includes?("+38 093 494 43 62") }
      assert curator_lines.any? { |line| line.includes?("avatar_url") && line.includes?("https://www.gravatar.com/avatar/cdca9c28c426877a4c0d158f011996528949c385e9c7a620faaee2722d4802d4?d=mp&r=g&s=50") }
      assert_equal 1, curator_lines.count(&.includes?("signal_pressman"))
      refute curator_lines.any?(&.includes?("{"))
      refute curator_lines.any?(&.includes?("["))
      refute_includes output, "curators_contact_info"
      refute_includes output, "tg:@volnov"
      refute_includes output, "contacts_for_pressman"
      refute_includes output, "curator_contacts"
      refute_includes output, "@megazvezd"
      refute_includes output, "0979049727"
    end
  end

  def test_get_text_without_curator_data_is_unchanged_and_has_no_curator_heading
    with_server do |server|
      seed_fulfillment_request_with_request(server, 971, %({"id": 1, "product": {"name_uk": "Patch"}}))

      code, output, error = run_cli(["fulfillment-requests", "get", "971"], api_env(server))

      expected = <<-TEXT
        id          971
        state       approved
        request     1
        product     Patch
        reserved    4
        printed     2
        shipped     1
        created_at  2026-11-30T10:00:00Z
        updated_at  2026-11-30T10:00:00Z
        TEXT

      assert_equal 0, code
      assert_empty error
      assert_equal "#{expected}\n", output
      refute_includes output, "curator"
    end
  end

  def test_get_text_falls_back_to_request_contact_for_the_curator_section
    with_server do |server|
      seed_fulfillment_request_with_request(server, 972, %({"id": 1, "contact": "tg:@volnov", "product": {"name_uk": "Patch"}}))

      code, output, error = run_cli(["fulfillment-requests", "get", "972"], api_env(server))

      assert_equal 0, code
      assert_empty error
      body = section(output, "curator")
      refute_nil body, "missing curator section:\n#{output}"
      lines = body.not_nil!
      assert lines.any? { |line| line.strip.starts_with?("contact") && line.ends_with?("tg:@volnov") }, "missing contact line:\n#{output}"
      refute lines.any?(&.includes?("{"))
      refute lines.any?(&.includes?("["))
    end
  end

  def test_get_text_falls_back_to_product_contacts_for_the_curator_section
    with_server do |server|
      seed_fulfillment_request_with_request(server, 973, %({"id": 1, "product": #{pressman_product_json}}))

      code, output, error = run_cli(["fulfillment-requests", "get", "973"], api_env(server))

      assert_equal 0, code
      assert_empty error
      body = section(output, "curator")
      refute_nil body, "missing curator section:\n#{output}"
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

  def test_get_in_json_keeps_the_curator_contact_data
    with_server do |server|
      seed_fulfillment_request_with_request(server, 974, sample_fulfillment_request_json)

      code, output, error = run_cli(["fulfillment-requests", "get", "974", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert_equal "974", parsed["id"].as_s
      assert_includes output, "Вольнов"
      assert_includes output, "volnov"
      assert_includes output, "hmbvb"
    end
  end

  def test_get_in_markdown_keeps_the_curator_contact_data
    with_server do |server|
      seed_fulfillment_request_with_request(server, 975, sample_fulfillment_request_json)

      code, output, error = run_cli(["fulfillment-requests", "get", "975", "--format=markdown"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "Вольнов"
      assert_includes output, "volnov"
      assert_includes output, "hmbvb"
    end
  end

  def test_get_omits_the_curator_section_for_null_or_empty_curators_contact_info
    ["null", "[]"].each_with_index do |value, index|
      with_server do |server|
        id = 976 + index
        request_json = %({"id": 1, "product": {"name_uk": "Patch"}, "curators_contact_info": #{value}})
        seed_fulfillment_request_with_request(server, id, request_json)

        code, output, error = run_cli(["fulfillment-requests", "get", "#{id}"], api_env(server))

        assert_equal 0, code, value
        assert_empty error, value
        refute_includes output, "curator", value
        refute_includes output, "null", value
        assert_equal %w[id state request product reserved printed shipped created_at updated_at], output.lines.map(&.split(/\s+/, 2).first), value
      end
    end
  end

  def test_get_text_sanitizes_description_uk_and_ignores_description_en_and_legacy
    with_server do |server|
      seed_fulfillment_request_with_request(server, 1020, %q({"id": 1, "description": "Legacy description", "description_uk": "<div>Опис&nbsp;деталей</div>", "description_en": "<p>English description</p>", "product": {"name_uk": "Patch"}}))

      code, output, error = run_cli(["fulfillment-requests", "get", "1020"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal ["  Опис деталей"], section(output, "description")
      refute_includes output, "English description"
      refute_includes output, "Legacy description"
      refute_includes output, "description_uk"
      refute_includes output, "description_en"
      refute_includes output, "<div"
      refute_includes output, "&nbsp;"
    end
  end

  def test_get_text_falls_back_to_description_en_when_description_uk_is_blank_html
    [
      %q({"id": 1, "description_uk": "<p>&nbsp;</p>", "description_en": "<div>English&nbsp;text</div>", "product": {"name_uk": "Patch"}}),
      %q({"id": 1, "description_en": "<div>English&nbsp;text</div>", "product": {"name_uk": "Patch"}}),
    ].each_with_index do |request_json, index|
      with_server do |server|
        id = 1021 + index
        seed_fulfillment_request_with_request(server, id, request_json)

        code, output, error = run_cli(["fulfillment-requests", "get", "#{id}"], api_env(server))

        assert_equal 0, code, request_json
        assert_empty error, request_json
        assert_equal ["  English text"], section(output, "description"), request_json
        refute_includes output, "<div"
        refute_includes output, "&nbsp;"
      end
    end
  end

  def test_get_text_omits_the_description_section_when_both_are_blank_or_missing
    with_server do |server|
      seed_fulfillment_request_with_request(server, 1023, %q({"id": 1, "description": "Legacy description", "description_uk": "<div>&nbsp;</div>", "description_en": "<p></p>", "product": {"name_uk": "Patch"}}))

      code, output, error = run_cli(["fulfillment-requests", "get", "1023"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_nil section(output, "description"), "unexpected description section:\n#{output}"
      refute output.lines.any? { |line| line.rstrip == "description" }
      refute_includes output, "Legacy description"
      refute_includes output, "description_uk"
      refute_includes output, "description_en"
    end
  end

  def test_get_in_json_and_markdown_keep_raw_description_fields
    with_server do |server|
      seed_fulfillment_request_with_request(server, 1024, %q({"id": 1, "description_uk": "Опис", "description_en": "<b>Description</b>", "product": {"name_uk": "Patch"}}))

      code, output, error = run_cli(["fulfillment-requests", "get", "1024", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert_equal "Опис", parsed["description_uk"].as_s
      assert_equal "<b>Description</b>", parsed["description_en"].as_s

      code, output, error = run_cli(["fulfillment-requests", "get", "1024", "--format=markdown"], api_env(server))
      lines = output.lines
      headings = lines[0].split('|')[1...-1].map(&.strip)
      cells = lines[2].split('|')[1...-1].map(&.strip)

      assert_equal 0, code
      assert_empty error
      assert_equal "Опис", cells[headings.index("description_uk").not_nil!]
      assert_equal "<b>Description</b>", cells[headings.index("description_en").not_nil!]
    end
  end

  def test_get_in_json_and_markdown_omit_empty_description_fields
    with_server do |server|
      seed_fulfillment_request_with_request(server, 1025, %q({"id": 1, "description_uk": "", "description_en": "", "product": {"name_uk": "Patch"}}))

      code, output, error = run_cli(["fulfillment-requests", "get", "1025", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      refute parsed.as_h.has_key?("description_uk")
      refute parsed.as_h.has_key?("description_en")

      code, output, error = run_cli(["fulfillment-requests", "get", "1025", "--format=markdown"], api_env(server))
      headings = output.lines[0].split('|')[1...-1].map(&.strip)

      assert_equal 0, code
      assert_empty error
      refute_includes headings, "description_uk"
      refute_includes headings, "description_en"
    end
  end

  def test_get_text_renders_instruction_files_as_blocks
    with_server do |server|
      seed_fulfillment_request_with_request(server, 1026, %({"id": 1, "product": {"name_uk": "Patch", "pressman_instruction_files": [{"filename": "Як_покращити_якість_3D_друку_v07.pdf", "url": "https://example.org/files/instruction1.pdf"}, {"filename": "W94611_1.pdf", "url": "https://example.org/files/W94611_1.pdf"}]}}))

      code, output, error = run_cli(["fulfillment-requests", "get", "1026"], api_env(server))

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

  def test_get_text_omits_instructions_when_missing_null_or_empty
    [
      %({"id": 1, "product": {"name_uk": "Patch"}}),
      %({"id": 1, "product": {"name_uk": "Patch", "pressman_instruction_files": null}}),
      %({"id": 1, "product": {"name_uk": "Patch", "pressman_instruction_files": []}}),
    ].each_with_index do |request_json, index|
      with_server do |server|
        id = 1027 + index
        seed_fulfillment_request_with_request(server, id, request_json)

        code, output, error = run_cli(["fulfillment-requests", "get", "#{id}"], api_env(server))

        assert_equal 0, code, request_json
        assert_empty error, request_json
        assert_nil section(output, "instructions"), "unexpected instructions section:\n#{output}"
        refute output.lines.any? { |line| line.rstrip == "instructions" }, request_json
        refute_includes output, "pressman_instruction_files", request_json
      end
    end
  end

  def test_get_in_json_and_markdown_keep_instruction_files_and_audio_fields
    with_server do |server|
      seed_fulfillment_request_with_request(server, 1030, %({"id": 1, "product": {"name_uk": "Patch", "pressman_instruction_files": [{"filename": "Як_покращити_якість_3D_друку_v07.pdf", "url": "https://example.org/files/instruction1.pdf"}], "audio_instruction_file_for_pressman": "https://example.org/audio/one.mp3"}}))

      code, output, error = run_cli(["fulfillment-requests", "get", "1030", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      refute_nil parsed
      assert_includes output, "pressman_instruction_files"
      assert_includes output, "audio_instruction_file_for_pressman"
      assert_includes output, "Як_покращити_якість_3D_друку_v07.pdf"
      assert_includes output, "https://example.org/files/instruction1.pdf"
      assert_includes output, "https://example.org/audio/one.mp3"

      code, output, error = run_cli(["fulfillment-requests", "get", "1030", "--format=markdown"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "pressman_instruction_files"
      assert_includes output, "audio_instruction_file_for_pressman"
      assert_includes output, "Як_покращити_якість_3D_друку_v07.pdf"
      assert_includes output, "https://example.org/audio/one.mp3"
    end
  end

  def test_get_shows_localized_variant_options_after_variant_in_all_formats
    with_server do |server|
      seed_fulfillment_request_with_request(server, 1031, %({"id": 1, "product": {"name_uk": "Заготовка"}, "product_variant": {"sku": "MEGA", "slug": "Standard", "options": [{"variant": "Детонатор", "variant_uk": "Детонатор", "variant_en": "", "value": "КД-8С", "value_uk": "КД-8С", "value_en": ""}]}}))

      code, output, error = run_cli(["fulfillment-requests", "get", "1031"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "variant     MEGA (Детонатор: КД-8С)", output.lines[4]
      assert_equal "options     Детонатор: КД-8С", output.lines[5]

      code, output, error = run_cli(["fulfillment-requests", "get", "1031", "--format=json"], api_env(server))
      parsed = JSON.parse(output)
      keys = parsed.as_h.keys

      assert_equal 0, code
      assert_empty error
      assert_equal "MEGA (Детонатор: КД-8С)", parsed["variant"].as_s
      assert_equal "Детонатор: КД-8С", parsed["options"].as_s
      assert_equal keys.index("variant").not_nil! + 1, keys.index("options").not_nil!

      code, output, error = run_cli(["fulfillment-requests", "get", "1031", "--format=markdown"], api_env(server))
      lines = output.lines
      headings = lines[0].split('|')[1...-1].map(&.strip)
      cells = lines[2].split('|')[1...-1].map(&.strip)

      assert_equal 0, code
      assert_empty error
      assert_equal headings.index("variant").not_nil! + 1, headings.index("options").not_nil!
      assert_equal "Детонатор: КД-8С", cells[headings.index("options").not_nil!]
    end
  end

  def test_get_text_shows_quality_check_passed_and_not_passed_with_top_level_priority
    cases = [
      {top: %("quality_check_passed": false), request: %q({"id": 1, "quality_check_passed": true, "product": {"name_uk": "Patch"}}), expected: ["  not passed"]},
      {top: "", request: %q({"id": 1, "quality_check_passed": false, "product": {"name_uk": "Patch"}}), expected: ["  not passed"]},
      {top: "", request: %q({"id": 1, "quality_check_passed": "false", "product": {"name_uk": "Patch"}}), expected: ["  not passed"]},
      {top: %("quality_check_passed": true), request: %q({"id": 1, "quality_check_passed": false, "product": {"name_uk": "Patch"}}), expected: ["  passed"]},
      {top: "", request: %q({"id": 1, "quality_check_passed": true, "product": {"name_uk": "Patch"}}), expected: ["  passed"]},
      {top: %("quality_check_passed": "false"), request: %q({"id": 1, "quality_check_passed": true, "product": {"name_uk": "Patch"}}), expected: ["  not passed"]},
      {top: %("quality_check_passed": "true"), request: %q({"id": 1, "quality_check_passed": false, "product": {"name_uk": "Patch"}}), expected: ["  passed"]},
    ]

    cases.each_with_index do |entry, index|
      with_server do |server|
        id = 1032 + index
        seed_fulfillment_request_with_request(server, id, entry[:request], entry[:top])

        code, output, error = run_cli(["fulfillment-requests", "get", "#{id}"], api_env(server))

        assert_equal 0, code, entry[:request]
        assert_empty error, entry[:request]
        refute_includes output, "quality_check_passed", entry[:request]
        assert_equal entry[:expected], section(output, "quality_check"), entry[:request]
      end
    end
  end

  def test_get_in_json_and_markdown_keep_quality_check_passed
    cases = [
      {top: %("quality_check_passed": false), request: %q({"id": 1, "quality_check_passed": true, "product": {"name_uk": "Patch"}}), expected: "false"},
      {top: %("quality_check_passed": true), request: %q({"id": 1, "quality_check_passed": false, "product": {"name_uk": "Patch"}}), expected: "true"},
      {top: "", request: %q({"id": 1, "quality_check_passed": false, "product": {"name_uk": "Patch"}}), expected: "false"},
      {top: "", request: %q({"id": 1, "quality_check_passed": "true", "product": {"name_uk": "Patch"}}), expected: "true"},
      {top: %("quality_check_passed": "false"), request: %q({"id": 1, "product": {"name_uk": "Patch"}}), expected: "false"},
      {top: %("quality_check_passed": "true"), request: %q({"id": 1, "product": {"name_uk": "Patch"}}), expected: "true"},
    ]

    cases.each_with_index do |entry, index|
      with_server do |server|
        id = 1037 + index
        seed_fulfillment_request_with_request(server, id, entry[:request], entry[:top])

        code, output, error = run_cli(["fulfillment-requests", "get", "#{id}", "--format=json"], api_env(server))
        parsed = JSON.parse(output)

        assert_equal 0, code, entry[:request]
        assert_empty error, entry[:request]
        assert_equal entry[:expected], parsed["quality_check_passed"].as_s

        code, output, error = run_cli(["fulfillment-requests", "get", "#{id}", "--format=markdown"], api_env(server))
        lines = output.lines
        headings = lines[0].split('|')[1...-1].map(&.strip)
        cells = lines[2].split('|')[1...-1].map(&.strip)

        assert_equal 0, code, entry[:request]
        assert_empty error, entry[:request]
        assert_equal "quality_check_passed", headings.last
        assert_equal entry[:expected], cells[headings.index("quality_check_passed").not_nil!]
      end
    end
  end

  def test_get_omits_quality_check_when_missing_null_or_blank_everywhere
    cases = [
      {top: "", request: %({"id": 1, "product": {"name_uk": "Patch"}})},
      {top: %("quality_check_passed": null), request: %({"id": 1, "product": {"name_uk": "Patch"}})},
      {top: %("quality_check_passed": ""), request: %({"id": 1, "product": {"name_uk": "Patch"}})},
      {top: "", request: %({"id": 1, "quality_check_passed": null, "product": {"name_uk": "Patch"}})},
      {top: "", request: %({"id": 1, "quality_check_passed": "", "product": {"name_uk": "Patch"}})},
      {top: %("quality_check_passed": null), request: %({"id": 1, "quality_check_passed": null, "product": {"name_uk": "Patch"}})},
      {top: %("quality_check_passed": ""), request: %({"id": 1, "quality_check_passed": "", "product": {"name_uk": "Patch"}})},
    ]

    cases.each_with_index do |entry, index|
      with_server do |server|
        id = 1300 + index
        seed_fulfillment_request_with_request(server, id, entry[:request], entry[:top])

        label = "#{entry[:top]} #{entry[:request]}"
        code, output, error = run_cli(["fulfillment-requests", "get", "#{id}"], api_env(server))

        assert_equal 0, code, label
        assert_empty error, label
        assert_nil section(output, "quality_check"), label
        refute output.lines.any? { |line| line.rstrip == "quality_check" }, label
        refute_includes output, "quality_check", label
        refute_includes output, "null", label
        assert_includes output, "Patch", label

        code, output, error = run_cli(["fulfillment-requests", "get", "#{id}", "--format=json"], api_env(server))
        parsed = JSON.parse(output)

        assert_equal 0, code, label
        assert_empty error, label
        refute parsed.as_h.has_key?("quality_check_passed"), label
        refute_includes output, "quality_check", label
        refute_includes output, "null", label

        code, output, error = run_cli(["fulfillment-requests", "get", "#{id}", "--format=markdown"], api_env(server))

        assert_equal 0, code, label
        assert_empty error, label
        refute_includes output, "quality_check", label
        refute_includes output, "null", label
        assert_includes output, "Patch", label
      end
    end
  end

  def test_get_quality_check_ignores_whitespace_top_level_and_falls_back_to_nested
    with_server do |server|
      seed_fulfillment_request_with_request(
        server,
        1340,
        %({"id": 1, "quality_check_passed": false, "product": {"name_uk": "Patch"}}),
        %("quality_check_passed": "   "),
      )

      code, output, error = run_cli(["fulfillment-requests", "get", "1340"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal ["  not passed"], section(output, "quality_check")
      refute_includes output, "quality_check_passed"
      refute output.lines.any?(&.includes?("{"))
      refute output.lines.any?(&.includes?("["))

      code, output, error = run_cli(["fulfillment-requests", "get", "1340", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert_equal "false", parsed["quality_check_passed"].as_s

      code, output, error = run_cli(["fulfillment-requests", "get", "1340", "--format=markdown"], api_env(server))
      lines = output.lines
      headings = lines[0].split('|')[1...-1].map(&.strip)
      cells = lines[2].split('|')[1...-1].map(&.strip)

      assert_equal 0, code
      assert_empty error
      assert_equal "false", cells[headings.index("quality_check_passed").not_nil!]
      refute_includes output, "["
      refute_includes output, "{"
    end
  end

  def test_get_omits_invalid_quality_check_passed_string_without_nested_fallback
    with_server do |server|
      seed_fulfillment_request_with_request(
        server,
        1341,
        %({"id": 1, "product": {"name_uk": "Patch"}}),
        %("quality_check_passed": "yes"),
      )

      code, output, error = run_cli(["fulfillment-requests", "get", "1341"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_nil section(output, "quality_check")
      refute output.lines.any? { |line| line.rstrip == "quality_check" }
      refute_includes output, "quality_check"
      refute_includes output, "yes"

      code, output, error = run_cli(["fulfillment-requests", "get", "1341", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      refute parsed.as_h.has_key?("quality_check_passed")
      refute_includes output, "yes"

      code, output, error = run_cli(["fulfillment-requests", "get", "1341", "--format=markdown"], api_env(server))

      assert_equal 0, code
      assert_empty error
      refute_includes output, "quality_check"
      refute_includes output, "yes"
      assert_includes output, "Patch"
    end
  end

  def test_get_normalizes_quality_check_passed_boolean_string_with_surrounding_whitespace
    with_server do |server|
      seed_fulfillment_request_with_request(
        server,
        1342,
        %({"id": 1, "product": {"name_uk": "Patch"}}),
        %("quality_check_passed": " true "),
      )

      code, output, error = run_cli(["fulfillment-requests", "get", "1342"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal ["  passed"], section(output, "quality_check")
      refute_includes output, "quality_check_passed"

      code, output, error = run_cli(["fulfillment-requests", "get", "1342", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert_equal "true", parsed["quality_check_passed"].as_s

      code, output, error = run_cli(["fulfillment-requests", "get", "1342", "--format=markdown"], api_env(server))
      lines = output.lines
      headings = lines[0].split('|')[1...-1].map(&.strip)
      raw_cells = lines[2].split('|')[1...-1]

      assert_equal 0, code
      assert_empty error
      assert_equal " true                 ", raw_cells[headings.index("quality_check_passed").not_nil!]
    end
  end

  def test_get_omits_quality_check_comment_when_quality_check_passed_is_missing
    with_server do |server|
      seed_fulfillment_request_with_request(
        server,
        1343,
        %({"id": 1, "product": {"name_uk": "Patch"}}),
        %("quality_check_comment": "Looks good"),
      )

      code, output, error = run_cli(["fulfillment-requests", "get", "1343"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_nil section(output, "quality_check")
      refute output.lines.any? { |line| line.rstrip == "quality_check" }
      refute_includes output, "quality_check"
      refute_includes output, "comment:"
      refute_includes output, "quality_check_comment"
      refute_includes output, "Looks good"

      code, output, error = run_cli(["fulfillment-requests", "get", "1343", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      refute parsed.as_h.has_key?("quality_check_passed")
      refute parsed.as_h.has_key?("quality_check_comment")
      refute_includes output, "quality_check"
      refute_includes output, "Looks good"

      code, output, error = run_cli(["fulfillment-requests", "get", "1343", "--format=markdown"], api_env(server))

      assert_equal 0, code
      assert_empty error
      refute_includes output, "quality_check"
      refute_includes output, "Looks good"
      assert_includes output, "Patch"
    end
  end

  def test_get_omits_non_scalar_quality_check_passed_values
    [%(["bad"]), %({"bad": "yes"})].each_with_index do |value, index|
      with_server do |server|
        id = 1344 + index
        seed_fulfillment_request_with_request(
          server,
          id,
          %({"id": 1, "product": {"name_uk": "Patch"}}),
          %("quality_check_passed": #{value}),
        )

        code, output, error = run_cli(["fulfillment-requests", "get", "#{id}"], api_env(server))

        assert_equal 0, code, value
        assert_empty error, value
        assert_nil section(output, "quality_check"), value
        refute output.lines.any? { |line| line.rstrip == "quality_check" }, value
        refute_includes output, "quality_check", value
        refute_includes output, "bad", value
        refute_includes output, "yes", value
        refute output.lines.any?(&.includes?("{")), value
        refute output.lines.any?(&.includes?("[")), value

        code, output, error = run_cli(["fulfillment-requests", "get", "#{id}", "--format=json"], api_env(server))
        parsed = JSON.parse(output)

        assert_equal 0, code, value
        assert_empty error, value
        refute parsed.as_h.has_key?("quality_check_passed"), value
        refute_includes output, "bad", value
        refute_includes output, "yes", value

        code, output, error = run_cli(["fulfillment-requests", "get", "#{id}", "--format=markdown"], api_env(server))

        assert_equal 0, code, value
        assert_empty error, value
        refute_includes output, "quality_check", value
        refute_includes output, "bad", value
        refute_includes output, "yes", value
        assert_includes output, "Patch", value
      end
    end
  end

  def test_get_falls_back_to_nested_when_top_level_quality_check_is_non_scalar
    cases = [
      {top: %("quality_check_passed": ["bad"]), nested: false, expected_lines: ["  not passed"], json_value: "false"},
      {top: %("quality_check_passed": {"bad": "yes"}), nested: true, expected_lines: ["  passed"], json_value: "true"},
    ]

    cases.each_with_index do |entry, index|
      with_server do |server|
        id = 1346 + index
        request_json = %({"id": 1, "quality_check_passed": #{entry[:nested]}, "product": {"name_uk": "Patch"}})
        seed_fulfillment_request_with_request(server, id, request_json, entry[:top])

        code, output, error = run_cli(["fulfillment-requests", "get", "#{id}"], api_env(server))

        assert_equal 0, code, entry[:top]
        assert_empty error, entry[:top]
        assert_equal entry[:expected_lines], section(output, "quality_check"), entry[:top]
        refute_includes output, "quality_check_passed", entry[:top]
        refute_includes output, "bad", entry[:top]
        refute_includes output, "yes", entry[:top]
        refute output.lines.any?(&.includes?("{")), entry[:top]
        refute output.lines.any?(&.includes?("[")), entry[:top]

        code, output, error = run_cli(["fulfillment-requests", "get", "#{id}", "--format=json"], api_env(server))
        parsed = JSON.parse(output)

        assert_equal 0, code, entry[:top]
        assert_empty error, entry[:top]
        assert_equal entry[:json_value], parsed["quality_check_passed"]?.try(&.as_s?), entry[:top]
        refute_includes output, "bad", entry[:top]
        refute_includes output, "yes", entry[:top]

        code, output, error = run_cli(["fulfillment-requests", "get", "#{id}", "--format=markdown"], api_env(server))
        lines = output.lines
        headings = lines[0].split('|')[1...-1].map(&.strip)
        cells = lines[2].split('|')[1...-1].map(&.strip)

        assert_equal 0, code, entry[:top]
        assert_empty error, entry[:top]
        assert_equal entry[:json_value], cells[headings.index("quality_check_passed").not_nil!], entry[:top]
        refute_includes output, "bad", entry[:top]
        refute_includes output, "yes", entry[:top]
      end
    end
  end

  def test_get_text_renders_quality_check_comment_inside_the_section
    cases = [
      {passed: "true", comment: "Looks good", expected: ["  passed", "  comment: Looks good"]},
      {passed: "false", comment: "Fix the layer shift", expected: ["  not passed", "  comment: Fix the layer shift"]},
    ]

    cases.each_with_index do |entry, index|
      with_server do |server|
        id = 1310 + index
        seed_fulfillment_request_with_request(
          server,
          id,
          %({"id": 1, "product": {"name_uk": "Patch"}}),
          %("quality_check_passed": #{entry[:passed]}, "quality_check_comment": #{entry[:comment].to_json}),
        )

        code, output, error = run_cli(["fulfillment-requests", "get", "#{id}"], api_env(server))

        assert_equal 0, code, entry[:comment]
        assert_empty error, entry[:comment]
        assert_equal entry[:expected], section(output, "quality_check"), entry[:comment]
        refute_includes output, "quality_check_comment", entry[:comment]
      end
    end
  end

  def test_get_omits_blank_or_null_quality_check_comment
    [%("quality_check_comment": null), %("quality_check_comment": "")].each_with_index do |comment, index|
      with_server do |server|
        id = 1320 + index
        seed_fulfillment_request_with_request(
          server,
          id,
          %({"id": 1, "product": {"name_uk": "Patch"}}),
          %("quality_check_passed": true, #{comment}),
        )

        code, output, error = run_cli(["fulfillment-requests", "get", "#{id}"], api_env(server))

        assert_equal 0, code, comment
        assert_empty error, comment
        assert_equal ["  passed"], section(output, "quality_check"), comment
        refute_includes output, "comment:", comment
        refute_includes output, "quality_check_comment", comment

        code, output, error = run_cli(["fulfillment-requests", "get", "#{id}", "--format=json"], api_env(server))
        parsed = JSON.parse(output)

        assert_equal 0, code, comment
        assert_empty error, comment
        refute parsed.as_h.has_key?("quality_check_comment"), comment
        refute_includes output, "null", comment

        code, output, error = run_cli(["fulfillment-requests", "get", "#{id}", "--format=markdown"], api_env(server))

        assert_equal 0, code, comment
        assert_empty error, comment
        refute_includes output, "quality_check_comment", comment
        refute_includes output, "null", comment
      end
    end
  end

  def test_get_in_json_and_markdown_keep_quality_check_comment
    with_server do |server|
      seed_fulfillment_request_with_request(
        server,
        1325,
        %({"id": 1, "product": {"name_uk": "Patch"}}),
        %("quality_check_passed": false, "quality_check_comment": "Fix the layer shift"),
      )

      code, output, error = run_cli(["fulfillment-requests", "get", "1325", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert_equal "false", parsed["quality_check_passed"].as_s
      assert_equal "Fix the layer shift", parsed["quality_check_comment"]?.try(&.as_s)

      code, output, error = run_cli(["fulfillment-requests", "get", "1325", "--format=markdown"], api_env(server))
      lines = output.lines
      headings = lines[0].split('|')[1...-1].map(&.strip)
      cells = lines[2].split('|')[1...-1].map(&.strip)

      assert_equal 0, code
      assert_empty error
      assert_equal "false", cells[headings.index("quality_check_passed").not_nil!]
      assert_equal "Fix the layer shift", cells[headings.index("quality_check_comment").not_nil!]
    end
  end

  def test_get_in_color_shows_quality_check_section_for_true_and_false
    cases = [
      {value: "true", expected: ["  passed"]},
      {value: "false", expected: ["  not passed"]},
    ]

    cases.each_with_index do |entry, index|
      with_server do |server|
        id = 1330 + index
        seed_fulfillment_request_with_request(
          server,
          id,
          %({"id": 1, "product": {"name_uk": "Patch"}}),
          %("quality_check_passed": #{entry[:value]}),
        )

        code, output, error = run_cli(["fulfillment-requests", "get", "#{id}", "--color"], api_env(server))

        assert_equal 0, code, entry[:value]
        assert_empty error, entry[:value]
        assert_includes output, "\e[", entry[:value]
        plain = output.gsub(/\e\[[0-9;]*m/, "")
        assert_equal entry[:expected], section(plain, "quality_check"), entry[:value]
        refute_includes plain, "quality_check_passed", entry[:value]
      end
    end
  end

  def test_get_text_orders_description_instructions_curator_and_quality_check_after_flat_fields
    with_server do |server|
      request_json = %({"id": 1, "description_uk": "<p>Опис</p>", "product": {"name_uk": "Patch", "pressman_instruction_files": [{"filename": "instruction.pdf", "url": "https://example.org/instruction.pdf"}]}, "product_print_specs": [{"name": "Spec A", "quantity": 2, "stl_filename": "model.stl", "stl_file_url": "https://example.org/model.stl"}], "curators_contact_info": [{"nickname": "Olena", "telegram": "@olena"}], "quality_check_passed": true, "quality_check_comment": "Looks good"})
      seed_fulfillment_request_with_request(server, 1039, request_json, %("fulfillment_reports": #{sample_fulfillment_reports_json}))

      code, output, error = run_cli(["fulfillment-requests", "get", "1039"], api_env(server))

      assert_equal 0, code
      assert_empty error
      titles = ["description", "instructions", "print_specs", "stl_files", "curator", "fulfillment_reports", "quality_check"]
      indexes = titles.map do |title|
        index = output.index("\n#{title}\n")
        assert index, "missing #{title} section in:\n#{output}"
        index.not_nil!
      end
      assert_equal indexes.sort, indexes
      product_index = output.index("\nproduct")
      refute_nil product_index
      assert product_index.not_nil! < indexes.first
      assert_equal ["  Опис"], section(output, "description")
      assert_equal ["  passed", "  comment: Looks good"], section(output, "quality_check")

      code, output, error = run_cli(["fulfillment-requests", "get", "1039", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      keys = parsed.as_h.keys
      ["print_specs", "curators_contact_info", "description_uk", "pressman_instruction_files", "fulfillment_reports"].each do |key|
        assert_includes keys, key
        assert keys.index(key).not_nil! < keys.index("quality_check_passed").not_nil!, key
      end
      assert_equal "true", parsed["quality_check_passed"].as_s
      assert_equal "Looks good", parsed["quality_check_comment"].as_s
    end
  end

  def test_get_text_falls_back_to_the_real_admin_user_shape_for_curator
    with_server do |server|
      seed_fulfillment_request_with_request(server, 1040, %({"id": 1, "user": {"id": 77, "code": "CUR77", "name": "Olena Kovalenko", "nickname": "olena", "telegram": "@olena"}, "product": {"name_uk": "Patch"}}))

      code, output, error = run_cli(["fulfillment-requests", "get", "1040"], api_env(server))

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

  def test_get_in_json_keeps_the_real_admin_user_curator_data
    with_server do |server|
      seed_fulfillment_request_with_request(server, 1041, %({"id": 1, "user": {"id": 77, "code": "CUR77", "name": "Olena Kovalenko", "nickname": "olena", "telegram": "@olena"}, "product": {"name_uk": "Patch"}}))

      code, output, error = run_cli(["fulfillment-requests", "get", "1041", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      refute_nil parsed
      assert_includes output, "Olena Kovalenko"
      assert_includes output, "olena"
      assert_includes output, "@olena"
    end
  end

  def test_get_in_markdown_keeps_the_real_admin_user_curator_data
    with_server do |server|
      seed_fulfillment_request_with_request(server, 1042, %({"id": 1, "user": {"id": 77, "code": "CUR77", "name": "Olena Kovalenko", "nickname": "olena", "telegram": "@olena"}, "product": {"name_uk": "Patch"}}))

      code, output, error = run_cli(["fulfillment-requests", "get", "1042", "--format=markdown"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "Olena Kovalenko"
      assert_includes output, "olena"
      assert_includes output, "@olena"
    end
  end

  def test_get_in_json_keeps_partial_curators_contact_info
    with_server do |server|
      seed_fulfillment_request_with_request(server, 1043, %({"id": 1, "curators_contact_info": [{"nickname": "Olena", "telegram": "@olena"}], "product": {"name_uk": "Patch"}}))

      code, output, error = run_cli(["fulfillment-requests", "get", "1043", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert parsed.as_h.has_key?("curators_contact_info")
      assert_includes output, "Olena"
      assert_includes output, "@olena"
      refute_includes output, "phone"
      refute_includes output, "email"
    end
  end

  def test_get_in_markdown_keeps_partial_curators_contact_info
    with_server do |server|
      seed_fulfillment_request_with_request(server, 1044, %({"id": 1, "curators_contact_info": [{"nickname": "Olena", "telegram": "@olena"}], "product": {"name_uk": "Patch"}}))

      code, output, error = run_cli(["fulfillment-requests", "get", "1044", "--format=markdown"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "Olena"
      assert_includes output, "@olena"
      refute_includes output, "phone"
      refute_includes output, "email"
    end
  end

  def test_get_in_json_omits_null_and_missing_curators_contact_info
    [
      %({"id": 1, "curators_contact_info": null, "product": {"name_uk": "Patch"}}),
      %({"id": 1, "product": {"name_uk": "Patch"}}),
    ].each_with_index do |request_json, index|
      with_server do |server|
        id = 1045 + index
        seed_fulfillment_request_with_request(server, id, request_json)

        code, output, error = run_cli(["fulfillment-requests", "get", "#{id}", "--format=json"], api_env(server))
        parsed = JSON.parse(output)

        assert_equal 0, code, request_json
        assert_empty error, request_json
        refute parsed.as_h.has_key?("curators_contact_info"), request_json
        refute_includes output, "null", request_json
      end
    end
  end

  def test_get_in_markdown_omits_null_and_missing_curators_contact_info
    [
      %({"id": 1, "curators_contact_info": null, "product": {"name_uk": "Patch"}}),
      %({"id": 1, "product": {"name_uk": "Patch"}}),
    ].each_with_index do |request_json, index|
      with_server do |server|
        id = 1047 + index
        seed_fulfillment_request_with_request(server, id, request_json)

        code, output, error = run_cli(["fulfillment-requests", "get", "#{id}", "--format=markdown"], api_env(server))

        assert_equal 0, code, request_json
        assert_empty error, request_json
        refute_includes output, "curators_contact_info", request_json
        refute_includes output, "null", request_json
        assert_includes output, "Patch", request_json
      end
    end
  end

  def test_update_keeps_the_curator_section_and_json_curator_data
    with_server do |server|
      seed_fulfillment_request_with_request(server, 1049, sample_fulfillment_request_json)

      code, output, error = run_cli(["fulfillment-requests", "update", "1049", "--reserved=5"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "reserved    5"
      body = section(output, "curator")
      refute_nil body, "missing curator section:\n#{output}"
      lines = body.not_nil!
      assert lines.any? { |line| line.includes?("nickname") && line.includes?("Вольнов") }, "missing curator contact:\n#{output}"
      assert lines.any? { |line| line.includes?("telegram") && line.includes?("volnov") }, "missing curator telegram:\n#{output}"

      code, output, error = run_cli(["fulfillment-requests", "update", "1049", "--reserved=6", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert_equal "6", parsed["reserved"].as_s
      assert parsed.as_h.has_key?("curators_contact_info")
      assert_includes output, "Вольнов"
      assert_includes output, "volnov"
    end
  end

  def test_get_text_fetches_print_spec_stl_files_when_nested_request_is_print
    with_server do |server|
      seed_fulfillment_request_with_request(server, 1060, %({"id": 77, "type": "print", "product": {"name_uk": "Patch"}}))
      server.request_print_spec_records["77"] = JSON.parse(stl_print_specs_json).as_a

      code, output, error = run_cli(["fulfillment-requests", "get", "1060"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert server.calls.any? { |call| call.path == "/api/requests/77/print_specs" }
      assert_equal [
        "  - stl_filename  model-a.stl",
        "    stl_file_url  https://example.org/model-a.stl",
        "  - stl_filename  model-b.stl",
        "    stl_file_url  https://example.org/model-b.stl",
      ], section(output, "stl_files")
      body = section(output, "stl_files")
      body.try do |lines|
        refute lines.any?(&.includes?("{"))
        refute lines.any?(&.includes?("["))
      end
    end
  end

  def test_get_text_omits_stl_files_when_print_specs_have_no_stl_or_endpoint_fails
    cases = [
      {request: %({"id": 77, "type": "print", "product": {"name_uk": "Patch"}}), request_id: "77", specs: %q([{"name": "Plain Spec", "quantity": 1}])},
      {request: %({"id": 78, "type": "print", "product": {"name_uk": "Patch"}}), request_id: "78", specs: ""},
      {request: %({"id": 79, "type": "print", "product": {"name_uk": "Patch"}}), request_id: "79", specs: "[]"},
    ]

    cases.each_with_index do |entry, index|
      with_server do |server|
        id = 1061 + index
        seed_fulfillment_request_with_request(server, id, entry[:request])
        unless entry[:specs].empty?
          server.request_print_spec_records[entry[:request_id]] = JSON.parse(entry[:specs]).as_a
        end

        code, output, error = run_cli(["fulfillment-requests", "get", "#{id}"], api_env(server))

        assert_equal 0, code, entry[:request]
        assert_empty error, entry[:request]
        assert_nil section(output, "stl_files"), "unexpected stl_files section for #{entry[:request]}:\n#{output}"
        refute output.lines.any? { |line| line.rstrip == "stl_files" }, entry[:request]
        refute_includes output, "stl_filename", entry[:request]
      end
    end
  end

  def test_get_text_does_not_fetch_specs_or_show_stl_files_without_print_type_or_request_id
    [
      %({"id": 77, "product": {"name_uk": "Patch"}}),
      %({"type": "print", "product": {"name_uk": "Patch"}}),
    ].each_with_index do |request_json, index|
      with_server do |server|
        id = 1064 + index
        seed_fulfillment_request_with_request(server, id, request_json)
        server.request_print_spec_records["77"] = JSON.parse(stl_print_specs_json).as_a

        code, output, error = run_cli(["fulfillment-requests", "get", "#{id}"], api_env(server))

        assert_equal 0, code, request_json
        assert_empty error, request_json
        assert_equal ["/api/fulfillment_requests/#{id}"], server.calls.map(&.path), request_json
        assert_nil section(output, "stl_files"), request_json
        refute_includes output, "stl_files", request_json
      end
    end
  end

  def test_get_in_json_and_markdown_keep_print_spec_stl_files
    with_server do |server|
      seed_fulfillment_request_with_request(server, 1066, %({"id": 80, "type": "print", "product": {"name_uk": "Patch"}}))
      server.request_print_spec_records["80"] = JSON.parse(stl_print_specs_json).as_a

      code, output, error = run_cli(["fulfillment-requests", "get", "1066", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert parsed.as_h.has_key?("stl_files"), "missing stl_files key:\n#{output}"
      assert_includes output, "model-a.stl"
      assert_includes output, "https://example.org/model-a.stl"
      assert_includes output, "model-b.stl"
      assert_includes output, "https://example.org/model-b.stl"

      code, output, error = run_cli(["fulfillment-requests", "get", "1066", "--format=markdown"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "stl_files"
      assert_includes output, "model-a.stl"
      assert_includes output, "https://example.org/model-a.stl"
      assert_includes output, "model-b.stl"
      assert_includes output, "https://example.org/model-b.stl"
    end
  end

  def test_get_text_renders_print_specs_with_details_and_filament_names
    with_server do |server|
      seed_fulfillment_request_with_request(server, 1090, %({"id": 77, "type": "print", "product": {"name_uk": "Patch"}}))
      server.request_print_spec_records["77"] = [
        JSON.parse(%({"name": "Detailed Spec", "quantity": 2, "print_weight": 12.5, "supports": false, "color": "any", "filament_type_ids": [2, 3], "nozzle_diameters": ["0.4", "0.6"], "layer_height": "0.2", "infill": "20%", "bottom_layers": "3", "top_layers": "4", "wall_lines_count": "2", "model_height": 50, "model_length": 100, "model_width": 60, "print_time": 120, "resolution": 200, "optimized": true, "post_processing_enabled": true, "post_processing_uk": "<p>Фарбування&nbsp;деталей</p>", "post_processing_en": "<b>Painting</b>", "product_infill_type_id": 7, "supports_weight": 3.5})),
        JSON.parse(%({"id": 202, "name_uk": "Spec B", "nozzle_diameters": ["0.4"], "layer_height": "0.28", "stl_filename": "model-b.stl", "stl_file_url": "https://example.org/model-b.stl"})),
      ]

      code, output, error = run_cli(["fulfillment-requests", "get", "1090"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal 1, server.calls.count { |call| call.path == "/api/requests/77/print_specs" }
      assert_equal [
        "  - name: Detailed Spec",
        "    quantity: 2",
        "    print_details:",
        "      print_weight: 12.5",
        "      supports: false",
        "      color: any",
        "      filament_type_ids: ABS, PETG",
        "      nozzle_diameters: 0.4, 0.6",
        "      layer_height: 0.2",
        "      infill: 20%",
        "      bottom_layers: 3",
        "      top_layers: 4",
        "      wall_lines_count: 2",
        "      model_height: 50",
        "      model_length: 100",
        "      model_width: 60",
        "      print_time: 120",
        "      resolution: 200",
        "      optimized: true",
        "      post_processing_enabled: true",
        "      post_processing_uk: Фарбування деталей",
        "      post_processing_en: Painting",
        "      product_infill_type_id: 7",
        "      supports_weight: 3.5",
        "  - name: Spec B",
        "    quantity:",
        "    stl_filename: model-b.stl",
        "    stl_file_url: https://example.org/model-b.stl",
        "    print_details:",
        "      nozzle_diameters: 0.4",
        "      layer_height: 0.28",
      ], section(output, "print_specs")
      body = section(output, "print_specs")
      body.try do |lines|
        refute lines.any?(&.includes?("{"))
        refute lines.any?(&.includes?("["))
      end
      refute_includes output, "product_print_specs"
      assert_equal [
        "  - stl_filename  model-b.stl",
        "    stl_file_url  https://example.org/model-b.stl",
      ], section(output, "stl_files")
    end
  end

  def test_get_json_and_markdown_include_print_specs_strings
    with_server do |server|
      seed_fulfillment_request_with_request(server, 1091, %({"id": 77, "type": "print", "product": {"name_uk": "Patch"}}))
      server.request_print_spec_records["77"] = [
        JSON.parse(%({"name": "Spec A", "quantity": 2})),
        JSON.parse(%({"name_uk": "Spec B", "quantity": 3})),
        JSON.parse(%({"name": "Spec C"})),
      ]

      code, output, error = run_cli(["fulfillment-requests", "get", "1091", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert parsed.as_h.has_key?("print_specs"), "missing print_specs key:\n#{output}"
      assert_equal ["Spec A x 2", "Spec B x 3", "Spec C"], parsed["print_specs"].as_a.map(&.as_s)
      assert_equal 1, server.calls.count { |call| call.path == "/api/requests/77/print_specs" }

      code, output, error = run_cli(["fulfillment-requests", "get", "1091", "--format=markdown"], api_env(server))
      lines = output.lines
      headings = lines[0].split('|')[1...-1].map(&.strip)
      cells = lines[2].split('|')[1...-1].map(&.strip)

      assert_equal 0, code
      assert_empty error
      assert_includes headings, "print_specs"
      assert_equal "Spec A x 2, Spec B x 3, Spec C", cells[headings.index("print_specs").not_nil!]
      assert_equal 2, server.calls.count { |call| call.path == "/api/requests/77/print_specs" }
    end
  end

  def test_get_prefers_embedded_print_specs_without_fetching
    cases = [
      {
        request:     %({"id": 77, "type": "print", "product": {"name_uk": "Patch"}, "product_print_specs": [{"name": "Embedded A", "quantity": 2}]}),
        request_id:  "77",
        name:        "Embedded A",
        json_string: "Embedded A x 2",
      },
      {
        request:     %({"id": 78, "type": "print", "product": {"name_uk": "Patch"}, "print_specs": [{"name": "Embedded B", "quantity": 3}]}),
        request_id:  "78",
        name:        "Embedded B",
        json_string: "Embedded B x 3",
      },
    ]

    cases.each_with_index do |entry, index|
      with_server do |server|
        id = 1092 + index
        seed_fulfillment_request_with_request(server, id, entry[:request])
        server.request_print_spec_records[entry[:request_id]] = [
          JSON.parse(%({"name": "Remote Spec", "quantity": 9})),
        ]

        code, output, error = run_cli(["fulfillment-requests", "get", "#{id}"], api_env(server))

        assert_equal 0, code, entry[:request]
        assert_empty error, entry[:request]
        assert_includes output, entry[:name], entry[:request]
        refute_includes output, "Remote Spec", entry[:request]
        assert_equal 0, server.calls.count { |call| call.path == "/api/requests/#{entry[:request_id]}/print_specs" }, entry[:request]

        code, output, error = run_cli(["fulfillment-requests", "get", "#{id}", "--format=json"], api_env(server))
        parsed = JSON.parse(output)

        assert_equal 0, code, entry[:request]
        assert_empty error, entry[:request]
        assert parsed.as_h.has_key?("print_specs"), "missing print_specs key:\n#{output}"
        assert_equal [entry[:json_string]], parsed["print_specs"].as_a.map(&.as_s), entry[:request]
        assert_equal 0, server.calls.count { |call| call.path == "/api/requests/#{entry[:request_id]}/print_specs" }, entry[:request]
      end
    end
  end

  def test_get_uses_embedded_empty_print_specs_array_without_fetching
    cases = [
      {request: %({"id": 77, "type": "print", "product": {"name_uk": "Patch"}, "product_print_specs": []}), request_id: "77"},
      {request: %({"id": 78, "type": "print", "product": {"name_uk": "Patch"}, "print_specs": []}), request_id: "78"},
    ]

    cases.each_with_index do |entry, index|
      with_server do |server|
        id = 1094 + index
        seed_fulfillment_request_with_request(server, id, entry[:request])
        server.request_print_spec_records[entry[:request_id]] = [
          JSON.parse(%({"name": "Unexpected Spec", "quantity": 1})),
        ]

        code, output, error = run_cli(["fulfillment-requests", "get", "#{id}"], api_env(server))

        assert_equal 0, code, entry[:request]
        assert_empty error, entry[:request]
        refute_includes output, "Unexpected Spec", entry[:request]
        refute_includes output, "print_specs", entry[:request]
        assert_equal 0, server.calls.count { |call| call.path == "/api/requests/#{entry[:request_id]}/print_specs" }, entry[:request]

        code, output, error = run_cli(["fulfillment-requests", "get", "#{id}", "--format=json"], api_env(server))
        parsed = JSON.parse(output)

        assert_equal 0, code, entry[:request]
        assert_empty error, entry[:request]
        refute parsed.as_h.has_key?("print_specs"), entry[:request]
        assert_equal 0, server.calls.count { |call| call.path == "/api/requests/#{entry[:request_id]}/print_specs" }, entry[:request]

        code, output, error = run_cli(["fulfillment-requests", "get", "#{id}", "--format=markdown"], api_env(server))

        assert_equal 0, code, entry[:request]
        assert_empty error, entry[:request]
        refute_includes output, "print_specs", entry[:request]
        assert_equal 0, server.calls.count { |call| call.path == "/api/requests/#{entry[:request_id]}/print_specs" }, entry[:request]
      end
    end
  end

  def test_get_omits_malformed_embedded_print_specs_in_all_formats_without_fetching
    request_json = %({"id": 77, "type": "print", "product": {"name_uk": "Patch"}, "product_print_specs": ["not-a-spec", {"quantity": 9}, {"name_uk": {"x": 1}}]})

    with_server do |server|
      seed_fulfillment_request_with_request(server, 1096, request_json)
      server.request_print_spec_records["77"] = [
        JSON.parse(%({"name": "Unexpected Spec", "quantity": 1})),
      ]

      code, output, error = run_cli(["fulfillment-requests", "get", "1096"], api_env(server))

      assert_equal 0, code
      assert_empty error
      refute_includes output, "print_specs"
      refute_includes output, "Unexpected Spec"
      assert_equal 0, server.calls.count { |call| call.path == "/api/requests/77/print_specs" }

      code, output, error = run_cli(["fulfillment-requests", "get", "1096", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      refute parsed.as_h.has_key?("print_specs")
      assert_equal 0, server.calls.count { |call| call.path == "/api/requests/77/print_specs" }

      code, output, error = run_cli(["fulfillment-requests", "get", "1096", "--format=markdown"], api_env(server))

      assert_equal 0, code
      assert_empty error
      refute_includes output, "print_specs"
      assert_equal 0, server.calls.count { |call| call.path == "/api/requests/77/print_specs" }
    end
  end

  def test_get_fetches_print_specs_when_embedded_value_is_not_an_array
    ["null", %("nope"), "{}"].each_with_index do |value, index|
      with_server do |server|
        id = 1097 + index
        request_json = %({"id": 77, "type": "print", "product": {"name_uk": "Patch"}, "product_print_specs": #{value}})
        seed_fulfillment_request_with_request(server, id, request_json)
        server.request_print_spec_records["77"] = [
          JSON.parse(%({"name": "Fetched Spec", "quantity": 4})),
        ]

        code, output, error = run_cli(["fulfillment-requests", "get", "#{id}"], api_env(server))

        assert_equal 0, code, request_json
        assert_empty error, request_json
        assert_equal [
          "  - name: Fetched Spec",
          "    quantity: 4",
          "    print_details:",
        ], section(output, "print_specs"), request_json
        assert_equal 1, server.calls.count { |call| call.path == "/api/requests/77/print_specs" }, request_json
      end
    end
  end

  def test_get_ignores_missing_print_type_and_request_id
    cases = [
      %({"id": 77, "product": {"name_uk": "Patch"}}),
      %({"id": 77, "type": "plastic", "product": {"name_uk": "Patch"}}),
      %({"type": "print", "product": {"name_uk": "Patch"}}),
    ]

    cases.each_with_index do |request_json, index|
      with_server do |server|
        id = 1100 + index
        seed_fulfillment_request_with_request(server, id, request_json)
        server.request_print_spec_records["77"] = [
          JSON.parse(%({"name": "Unexpected Spec", "quantity": 1})),
        ]

        code, output, error = run_cli(["fulfillment-requests", "get", "#{id}"], api_env(server))

        assert_equal 0, code, request_json
        assert_empty error, request_json
        refute_includes output, "print_specs", request_json
        refute_includes output, "Unexpected Spec", request_json
        assert_equal 0, server.calls.count { |call| call.path == "/api/requests/77/print_specs" }, request_json

        code, output, error = run_cli(["fulfillment-requests", "get", "#{id}", "--format=json"], api_env(server))
        parsed = JSON.parse(output)

        assert_equal 0, code, request_json
        assert_empty error, request_json
        refute parsed.as_h.has_key?("print_specs"), request_json
        assert_equal 0, server.calls.count { |call| call.path == "/api/requests/77/print_specs" }, request_json

        code, output, error = run_cli(["fulfillment-requests", "get", "#{id}", "--format=markdown"], api_env(server))

        assert_equal 0, code, request_json
        assert_empty error, request_json
        refute_includes output, "print_specs", request_json
        assert_equal 0, server.calls.count { |call| call.path == "/api/requests/77/print_specs" }, request_json
      end
    end
  end

  def test_get_omits_print_specs_when_nested_request_is_missing
    with_server do |server|
      server.fulfillment_request_records.clear
      server.fulfillment_request_records << JSON.parse(
        %({"id": 1103, "state": "approved", "reserved": 4, "printed": 2, "shipped": 1, "created_at": "2026-11-30T10:00:00Z", "updated_at": "2026-11-30T10:00:00Z"}),
      )

      code, output, error = run_cli(["fulfillment-requests", "get", "1103"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "1103"
      refute_includes output, "print_specs"
      refute server.calls.any?(&.path.ends_with?("/print_specs"))

      code, output, error = run_cli(["fulfillment-requests", "get", "1103", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      refute parsed.as_h.has_key?("print_specs")
      refute server.calls.any?(&.path.ends_with?("/print_specs"))

      code, output, error = run_cli(["fulfillment-requests", "get", "1103", "--format=markdown"], api_env(server))

      assert_equal 0, code
      assert_empty error
      refute_includes output, "print_specs"
      refute server.calls.any?(&.path.ends_with?("/print_specs"))
    end
  end

  def test_get_treats_print_specs_endpoint_404_as_empty_in_all_formats
    with_server do |server|
      seed_fulfillment_request_with_request(server, 1104, %({"id": 78, "type": "print", "product": {"name_uk": "Patch"}}))

      code, output, error = run_cli(["fulfillment-requests", "get", "1104"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "Patch"
      refute_includes output, "print_specs"
      assert_equal 1, server.calls.count { |call| call.path == "/api/requests/78/print_specs" }

      code, output, error = run_cli(["fulfillment-requests", "get", "1104", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      refute parsed.as_h.has_key?("print_specs")
      assert_equal 2, server.calls.count { |call| call.path == "/api/requests/78/print_specs" }

      code, output, error = run_cli(["fulfillment-requests", "get", "1104", "--format=markdown"], api_env(server))

      assert_equal 0, code
      assert_empty error
      refute_includes output, "print_specs"
      assert_equal 3, server.calls.count { |call| call.path == "/api/requests/78/print_specs" }
    end
  end

  def test_get_reuses_cached_print_specs_between_runs
    with_server do |server|
      seed_fulfillment_request_with_request(server, 1105, %({"id": 77, "type": "print", "product": {"name_uk": "Patch"}}))
      server.request_print_spec_records["77"] = [
        JSON.parse(%({"name": "Cached Spec", "quantity": 2})),
      ]
      headers = HTTP::Headers.new
      headers["Cache-Control"] = "max-age=60"
      headers["Vary"] = "origin"
      server.path_headers["/api/requests/77/print_specs"] = headers

      2.times do
        code, output, error = run_cli(["fulfillment-requests", "get", "1105"], api_env(server))

        assert_equal 0, code
        assert_empty error
        assert_includes output, "Cached Spec"
        assert_equal [
          "  - name: Cached Spec",
          "    quantity: 2",
          "    print_details:",
        ], section(output, "print_specs")
      end

      assert_equal 1, server.calls.count { |call| call.path == "/api/requests/77/print_specs" }
    end
  end

  def test_update_surfaces_fetched_print_specs_in_all_formats
    ["text", "json", "markdown"].each do |output_format|
      with_server do |server|
        seed_fulfillment_request_with_request(server, 1106, %({"id": 77, "type": "print", "product": {"name_uk": "Patch"}}))
        server.request_print_spec_records["77"] = [
          JSON.parse(%({"name": "Update Spec", "quantity": 2, "filament_type_ids": [2, 3]})),
        ]
        args = ["fulfillment-requests", "update", "1106", "--reserved=5"]
        args << "--format=#{output_format}" unless output_format == "text"

        code, output, error = run_cli(args, api_env(server))

        assert_equal 0, code, output_format
        assert_empty error, output_format
        assert server.calls.any? { |call| call.method == "PUT" && call.path == "/api/fulfillment_requests/1106" }, output_format
        assert_equal 1, server.calls.count { |call| call.path == "/api/requests/77/print_specs" }, output_format
        case output_format
        when "text"
          assert_includes output, "reserved    5", output_format
          assert_equal [
            "  - name: Update Spec",
            "    quantity: 2",
            "    print_details:",
            "      filament_type_ids: ABS, PETG",
          ], section(output, "print_specs"), output_format
        when "json"
          parsed = JSON.parse(output)
          assert parsed.as_h.has_key?("print_specs"), "missing print_specs key:\n#{output}"
          assert_equal ["Update Spec x 2"], parsed["print_specs"].as_a.map(&.as_s), output_format
        when "markdown"
          lines = output.lines
          headings = lines[0].split('|')[1...-1].map(&.strip)
          cells = lines[2].split('|')[1...-1].map(&.strip)
          assert_includes headings, "print_specs", output_format
          assert_equal "Update Spec x 2", cells[headings.index("print_specs").not_nil!], output_format
        end
      end
    end
  end

  def test_update_treats_print_specs_404_as_empty
    with_server do |server|
      seed_fulfillment_request_with_request(server, 1107, %({"id": 404, "type": "print", "product": {"name_uk": "Patch"}}))

      code, output, error = run_cli(["fulfillment-requests", "update", "1107", "--reserved=5"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "reserved    5"
      refute_includes output, "print_specs"
      assert_equal 1, server.calls.count { |call| call.path == "/api/requests/404/print_specs" }
    end
  end

  def test_cancel_surfaces_embedded_print_specs_in_all_formats
    ["text", "json", "markdown"].each do |output_format|
      with_server do |server|
        seed_fulfillment_request_with_request(
          server,
          1108,
          %({"id": 78, "type": "print", "product": {"name_uk": "Patch"}, "product_print_specs": [{"name": "Cancel Spec", "quantity": 3}]}),
          state: "accepted",
        )
        server.request_print_spec_records["78"] = [
          JSON.parse(%({"name": "Remote Spec", "quantity": 9})),
        ]
        args = ["fulfillment-requests", "cancel", "1108"]
        args << "--format=#{output_format}" unless output_format == "text"

        code, output, error = run_cli(args, api_env(server))

        assert_equal 0, code, output_format
        assert_empty error, output_format
        assert server.calls.any? { |call| call.method == "POST" && call.path == "/api/fulfillment_requests/1108/cancel" }, output_format
        assert_equal 0, server.calls.count { |call| call.path == "/api/requests/78/print_specs" }, output_format
        refute_includes output, "Remote Spec", output_format
        case output_format
        when "text"
          assert_equal [
            "  - name: Cancel Spec",
            "    quantity: 3",
            "    print_details:",
          ], section(output, "print_specs"), output_format
        when "json"
          parsed = JSON.parse(output)
          assert parsed.as_h.has_key?("print_specs"), "missing print_specs key:\n#{output}"
          assert_equal ["Cancel Spec x 3"], parsed["print_specs"].as_a.map(&.as_s), output_format
        when "markdown"
          lines = output.lines
          headings = lines[0].split('|')[1...-1].map(&.strip)
          cells = lines[2].split('|')[1...-1].map(&.strip)
          assert_includes headings, "print_specs", output_format
          assert_equal "Cancel Spec x 3", cells[headings.index("print_specs").not_nil!], output_format
        end
      end
    end
  end

  def test_archive_surfaces_embedded_print_specs_in_all_formats
    ["text", "json", "markdown"].each do |output_format|
      with_server do |server|
        seed_fulfillment_request_with_request(
          server,
          1109,
          %({"id": 79, "type": "print", "product": {"name_uk": "Patch"}, "print_specs": [{"name": "Archive Spec", "quantity": 4}]}),
          state: "accepted",
        )
        server.request_print_spec_records["79"] = [
          JSON.parse(%({"name": "Remote Spec", "quantity": 9})),
        ]
        args = ["fulfillment-requests", "archive", "1109"]
        args << "--format=#{output_format}" unless output_format == "text"

        code, output, error = run_cli(args, api_env(server))

        assert_equal 0, code, output_format
        assert_empty error, output_format
        assert server.calls.any? { |call| call.method == "PUT" && call.path == "/api/fulfillment_requests/1109" }, output_format
        assert_equal 0, server.calls.count { |call| call.path == "/api/requests/79/print_specs" }, output_format
        refute_includes output, "Remote Spec", output_format
        case output_format
        when "text"
          assert_equal [
            "  - name: Archive Spec",
            "    quantity: 4",
            "    print_details:",
          ], section(output, "print_specs"), output_format
        when "json"
          parsed = JSON.parse(output)
          assert parsed.as_h.has_key?("print_specs"), "missing print_specs key:\n#{output}"
          assert_equal ["Archive Spec x 4"], parsed["print_specs"].as_a.map(&.as_s), output_format
        when "markdown"
          lines = output.lines
          headings = lines[0].split('|')[1...-1].map(&.strip)
          cells = lines[2].split('|')[1...-1].map(&.strip)
          assert_includes headings, "print_specs", output_format
          assert_equal "Archive Spec x 4", cells[headings.index("print_specs").not_nil!], output_format
        end
      end
    end
  end

  def test_get_text_renders_fulfillment_reports_with_tracking_entries
    with_server do |server|
      seed_fulfillment_request_with_request(server, 1067, %({"id": 1, "product": {"name_uk": "Patch"}}), %("fulfillment_reports": #{sample_fulfillment_reports_json}))

      code, output, error = run_cli(["fulfillment-requests", "get", "1067"], api_env(server))

      assert_equal 0, code
      assert_empty error
      body = section(output, "fulfillment_reports")
      refute_nil body, "missing fulfillment_reports section:\n#{output}"
      lines = body.not_nil!
      reports = parse_fulfillment_reports_text(lines)
      assert_equal 1, reports.size
      report = reports.first

      expected_fields = %w[
        id code created_at shipping_method quantity_sent weight product_print_weight
        ttn_status quality fulfillment_request_comment images_count
      ]
      assert_equal expected_fields.sort, report[:fields].keys.sort!
      assert_equal 1, report[:columns].uniq.size, "report keys are not aligned:\n#{output}"
      refute_includes lines, "tracking_entries.1.provider"

      fields = report[:fields]
      assert_equal "729031", fields["id"]
      assert_equal "DA261223150735449", fields["code"]
      assert_equal "2026-12-23T15:07:35Z", fields["created_at"]
      assert_equal "np", fields["shipping_method"]
      assert_equal "1", fields["quantity_sent"]
      assert_equal "23.12", fields["weight"]
      assert_equal "23.12", fields["product_print_weight"]
      assert_equal "registered", fields["ttn_status"]
      assert_equal "perfect", fields["quality"]
      assert_equal "Please pack carefully", fields["fulfillment_request_comment"]
      assert_equal "2", fields["images_count"]
      refute fields.has_key?("ttn")
      refute fields.has_key?("quality_notes")

      assert_equal 2, report[:tracking].size
      assert_equal 1, report[:tracking_columns].uniq.size, "tracking keys are not aligned:\n#{output}"
      report[:tracking].each do |entry|
        assert_equal %w[provider number note url status created_at].sort, entry.keys.sort!
      end
      first = report[:tracking][0]
      assert_equal "np", first["provider"]
      assert_equal "20450000000001", first["number"]
      assert_equal "first", first["note"]
      assert_equal "https://track.example/1", first["url"]
      assert_equal "in_transit", first["status"]
      assert_equal "2026-12-23T16:00:00Z", first["created_at"]
      second = report[:tracking][1]
      assert_equal "ukrposhta", second["provider"]
      assert_equal "UA123456", second["number"]
      assert_equal "second", second["note"]
      assert_equal "https://track.example/2", second["url"]
      assert_equal "delivered", second["status"]
      assert_equal "2026-12-24T10:00:00Z", second["created_at"]
      refute lines.any?(&.includes?("{"))
      refute lines.any?(&.includes?("["))
      assert_equal 0, server.calls.count { |call| call.path == "/api/fulfillment_reports" }
    end
  end

  def test_get_text_omits_fulfillment_reports_when_missing_null_or_empty
    [
      "",
      %("fulfillment_reports": null),
      %("fulfillment_reports": []),
    ].each_with_index do |extra, index|
      with_server do |server|
        id = 1068 + index
        request_json = %({"id": 1, "product": {"name_uk": "Patch"}})
        if extra.empty?
          seed_fulfillment_request_with_request(server, id, request_json)
        else
          seed_fulfillment_request_with_request(server, id, request_json, extra)
        end

        code, output, error = run_cli(["fulfillment-requests", "get", "#{id}"], api_env(server))

        assert_equal 0, code, extra
        assert_empty error, extra
        assert_nil section(output, "fulfillment_reports"), "unexpected fulfillment_reports section for #{extra}:\n#{output}"
        refute output.lines.any? { |line| line.rstrip == "fulfillment_reports" }, extra
        refute_includes output, "fulfillment_reports", extra
      end
    end
  end

  def test_get_in_json_and_markdown_keep_fulfillment_reports
    with_server do |server|
      seed_fulfillment_request_with_request(server, 1071, %({"id": 1, "product": {"name_uk": "Patch"}}), %("fulfillment_reports": #{sample_fulfillment_reports_json("20450000999999")}))

      code, output, error = run_cli(["fulfillment-requests", "get", "1071", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert parsed.as_h.has_key?("fulfillment_reports"), "missing fulfillment_reports key:\n#{output}"
      assert_includes output, "729031"
      assert_includes output, "DA261223150735449"
      assert_includes output, "20450000999999"
      assert_includes output, "20450000000001"
      assert_includes output, "UA123456"
      assert_includes output, "https://track.example/2"

      code, output, error = run_cli(["fulfillment-requests", "get", "1071", "--format=markdown"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "## fulfillment_reports"
      assert_includes output, "729031"
      assert_includes output, "DA261223150735449"
      assert_includes output, "20450000999999"
      assert_includes output, "20450000000001"
      assert_includes output, "UA123456"
      assert_includes output, "https://track.example/2"
      refute_includes output, %({"id":)
      assert_equal 0, server.calls.count { |call| call.path == "/api/fulfillment_reports" }
    end
  end

  def test_get_in_json_and_markdown_omit_empty_null_or_missing_fulfillment_reports
    [
      "",
      %("fulfillment_reports": null),
      %("fulfillment_reports": []),
    ].each_with_index do |extra, index|
      with_server do |server|
        id = 1072 + index
        request_json = %({"id": 1, "product": {"name_uk": "Patch"}})
        if extra.empty?
          seed_fulfillment_request_with_request(server, id, request_json)
        else
          seed_fulfillment_request_with_request(server, id, request_json, extra)
        end

        code, output, error = run_cli(["fulfillment-requests", "get", "#{id}", "--format=json"], api_env(server))
        parsed = JSON.parse(output)

        assert_equal 0, code, extra
        assert_empty error, extra
        refute parsed.as_h.has_key?("fulfillment_reports"), extra

        code, output, error = run_cli(["fulfillment-requests", "get", "#{id}", "--format=markdown"], api_env(server))

        assert_equal 0, code, extra
        assert_empty error, extra
        refute_includes output, "fulfillment_reports", extra
        assert_includes output, "Patch", extra
      end
    end
  end

  def test_get_fetches_related_fulfillment_reports_when_payload_has_no_key
    with_server do |server|
      request_id = 2001
      seed_fulfillment_request_with_request(server, request_id, %({"id": 1, "product": {"name_uk": "Patch"}}))
      server.fulfillment_report_records.clear
      server.fulfillment_report_records << JSON.parse(<<-JSON)
        {"id": 729031, "fulfillment_request_id": 2001, "code": "DA261223150735449", "quality": "perfect", "quantity_sent": 1, "ttn": "20450000000001", "ttn_status": "registered", "shipping_method": "np", "fulfillment_request_comment": "Please pack carefully", "created_at": "2026-12-23T15:07:35Z", "updated_at": "2026-12-23T15:10:00Z", "request": {"id": 77, "product": {"name_uk": "HIDDEN-REQUEST-A"}}, "request_product": {"code": "HIDDEN-PRODUCT-A", "name": "Hidden Product A"}, "images": [{"id": 31, "filename": "hidden-a.jpg"}], "check_quality_images": [{"id": 32, "filename": "hidden-check-a.jpg"}], "tracking_entries": [{"provider": "np", "number": "20450000000001", "note": "first", "url": "https://track.example/1", "status": "in_transit", "created_at": "2026-12-23T16:00:00Z"}]}
        JSON
      server.fulfillment_report_records << JSON.parse(<<-JSON)
        {"id": 729032, "fulfillment_request": {"id": 2001, "internal_note": "HIDDEN-FULFILLMENT-B"}, "code": "DA261223150735450", "quality": "ok", "quantity_sent": 2, "ttn": "20450000000002", "ttn_status": "untracked", "shipping_method": "datn", "created_at": 1700000000, "updated_at": 1700000005, "request": {"id": 78, "product": {"name_uk": "HIDDEN-REQUEST-B"}}, "request_product": {"code": "HIDDEN-PRODUCT-B"}, "images": [{"id": 33, "filename": "hidden-b.jpg"}], "check_quality_images": [{"id": 34, "filename": "hidden-check-b.jpg"}], "tracking_entries": [{"provider": "ukrposhta", "number": "UA123456", "status": "delivered", "created_at": "2026-12-24T10:00:00Z"}]}
        JSON

      code, output, error = run_cli(["fulfillment-requests", "get", request_id.to_s], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "/api/fulfillment_requests/2001", server.calls.first.path
      report_calls = server.calls.select { |call| call.path == "/api/fulfillment_reports" }
      assert_equal 1, report_calls.size
      query = URI::Params.parse(report_calls.first.query || "")
      assert_equal "2001", query["fulfillment_request_id"]
      assert_equal "1", query["page"]
      assert_equal "100", query["per_page"]

      body = section(output, "fulfillment_reports")
      refute_nil body, "missing fulfillment_reports section:\n#{output}"
      lines = body.not_nil!
      starts = lines.select(&.matches?(/\A  - id\s+/))
      assert_equal 2, starts.size, "multiple reports should each start with - id:\n#{output}"
      reports = parse_fulfillment_reports_text(lines)
      assert_equal 2, reports.size
      assert_equal "729031", reports[0][:fields]["id"]
      assert_equal "729032", reports[1][:fields]["id"]
      assert_equal 1, reports[0][:columns].uniq.size
      assert_equal 1, reports[1][:columns].uniq.size

      first = reports[0][:fields]
      assert_equal "DA261223150735449", first["code"]
      assert_equal "perfect", first["quality"]
      assert_equal "1", first["quantity_sent"]
      assert_equal "20450000000001", first["ttn"]
      assert_equal "registered", first["ttn_status"]
      assert_equal "np", first["shipping_method"]
      assert_equal "Please pack carefully", first["fulfillment_request_comment"]
      assert_equal "2026-12-23T15:07:35Z", first["created_at"]
      assert_equal "2026-12-23T15:10:00Z", first["updated_at"]
      assert_equal 1, reports[0][:tracking].size
      assert_equal "np", reports[0][:tracking][0]["provider"]
      assert_equal "20450000000001", reports[0][:tracking][0]["number"]
      assert_equal "https://track.example/1", reports[0][:tracking][0]["url"]
      assert_equal "2026-12-23T16:00:00Z", reports[0][:tracking][0]["created_at"]

      second = reports[1][:fields]
      assert_equal "DA261223150735450", second["code"]
      assert_equal "ok", second["quality"]
      assert_equal "2", second["quantity_sent"]
      assert_equal "2023-11-14T22:13:20Z", second["created_at"]
      assert_equal "2023-11-14T22:13:25Z", second["updated_at"]
      assert_equal "UA123456", reports[1][:tracking][0]["number"]
      nested_payload_keys = %w[request request_product images check_quality_images fulfillment_request]
      refute lines.any? { |line| nested_payload_keys.includes?(line.strip) },
        "related report text should omit nested payload sections:\n#{output}"
      %w[HIDDEN-REQUEST-A HIDDEN-REQUEST-B HIDDEN-FULFILLMENT-B HIDDEN-PRODUCT-A HIDDEN-PRODUCT-B hidden-a.jpg hidden-b.jpg].each do |marker|
        refute_includes output, marker
      end
      refute lines.any?(&.includes?("{"))
      refute lines.any?(&.includes?("["))

      code, output, error = run_cli(["fulfillment-requests", "get", request_id.to_s, "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      entries = parsed["fulfillment_reports"].as_a
      assert_equal 2, entries.size
      assert entries.all? { |entry| entry.raw.is_a?(String) }
      first_json = JSON.parse(entries[0].as_s)
      second_json = JSON.parse(entries[1].as_s)
      [first_json, second_json].each do |report|
        nested_payload_keys.each do |key|
          refute report.as_h.has_key?(key), "related report JSON should omit nested #{key}:\n#{report.to_json}"
        end
      end
      assert_equal 729031, first_json["id"].as_i
      assert_equal "DA261223150735449", first_json["code"].as_s
      assert_equal "Please pack carefully", first_json["fulfillment_request_comment"].as_s
      assert_equal 1, first_json["tracking_entries"].as_a.size
      assert_equal 729032, second_json["id"].as_i
      assert_equal "DA261223150735450", second_json["code"].as_s
      assert_equal 2, second_json["quantity_sent"].as_i
      assert_equal 1, second_json["tracking_entries"].as_a.size
      assert_equal "UA123456", second_json["tracking_entries"].as_a.first["number"].as_s
      %w[HIDDEN-REQUEST-A HIDDEN-REQUEST-B HIDDEN-FULFILLMENT-B HIDDEN-PRODUCT-A HIDDEN-PRODUCT-B hidden-a.jpg hidden-b.jpg].each do |marker|
        refute_includes output, marker
      end

      code, output, error = run_cli(["fulfillment-requests", "get", request_id.to_s, "--format=markdown"], api_env(server))
      assert_equal 0, code
      assert_empty error
      lines = output.chomp.split("\n")
      base_headings = markdown_table_cells(lines[0])
      base_cells = markdown_table_cells(lines[2])
      summary = base_cells[base_headings.index("fulfillment_reports").not_nil!]
      refute_includes summary, "{"
      refute_includes summary, "["
      assert_includes summary, "DA261223150735449"
      assert_includes summary, "DA261223150735450"

      heading_index = lines.index("## fulfillment_reports")
      refute_nil heading_index, "missing markdown fulfillment_reports section:\n#{output}"
      markdown_section = lines[(heading_index.not_nil! + 1)..]
      table_lines = markdown_section.select(&.starts_with?("|"))
      refute_empty table_lines
      report_headings = markdown_table_cells(table_lines.first)
      %w[
        id code quantity_sent quality ttn ttn_status shipping_method
        fulfillment_request_comment created_at updated_at
      ].each do |column|
        assert_includes report_headings, column
      end
      nested_payload_keys.each { |column| refute_includes report_headings, column }
      assert table_lines.any? { |line| line.includes?("729031") && line.includes?("DA261223150735449") }
      assert table_lines.any? { |line| line.includes?("729032") && line.includes?("DA261223150735450") }
      assert_includes output, "in_transit"
      assert_includes output, "https://track.example/1"
      assert_includes output, "UA123456"
      assert_includes output, "delivered"
      %w[HIDDEN-REQUEST-A HIDDEN-REQUEST-B HIDDEN-FULFILLMENT-B HIDDEN-PRODUCT-A HIDDEN-PRODUCT-B hidden-a.jpg hidden-b.jpg].each do |marker|
        refute_includes output, marker
      end
      refute_includes output, %({"id":)
      refute_includes output, %({"provider":)
      refute_includes output, "[{"
    end
  end

  def test_get_fetches_related_fulfillment_reports_filters_unrelated_records_strictly
    calls = [] of Tuple(String, String)
    page = <<-JSON
      {"total_pages":1,"total_count":6,"results":[
        {"id": 601, "fulfillment_request": null, "code": "UNRELATED-NULL", "quantity_sent": 1, "ttn": "20450000000601", "shipping_method": "np", "created_at": "2026-12-01T00:00:00Z"},
        {"id": 602, "fulfillment_request_id": 2100, "code": "MATCH-TOP", "quantity_sent": 2, "ttn": "20450000000602", "shipping_method": "np", "created_at": "2026-12-02T00:00:00Z", "tracking_entries": [{"provider": "np", "number": "20450000000602", "status": "in_transit"}]},
        {"id": 603, "code": "UNRELATED-MISSING", "quantity_sent": 3, "ttn": "20450000000603", "shipping_method": "np", "created_at": "2026-12-03T00:00:00Z"},
        {"id": 604, "fulfillment_request": {"id": 9999}, "code": "UNRELATED-NESTED", "quantity_sent": 4, "ttn": "20450000000604", "shipping_method": "np", "created_at": "2026-12-04T00:00:00Z"},
        {"id": 605, "fulfillment_request": {"id": 2100}, "code": "MATCH-NESTED", "quantity_sent": 5, "ttn": "20450000000605", "shipping_method": "np", "created_at": "2026-12-05T00:00:00Z"},
        {"id": 606, "fulfillment_request_id": 9999, "code": "UNRELATED-ID", "quantity_sent": 6, "ttn": "20450000000606", "shipping_method": "np", "created_at": "2026-12-06T00:00:00Z"}
      ]}
      JSON
    stub = HTTP::Server.new do |context|
      path = context.request.path
      query = context.request.query || ""
      calls << {path, query}
      context.response.content_type = "application/json"
      if path == "/api/fulfillment_reports"
        context.response.print(page)
      else
        context.response.print(%({"id": 2100, "state": "approved", "request": {"id": 1, "product": {"name_uk": "Patch"}}, "reserved": 4, "printed": 2, "shipped": 1, "created_at": "2026-11-30T10:00:00Z", "updated_at": "2026-11-30T10:00:00Z"}))
      end
    end
    address = stub.bind_tcp("127.0.0.1", 0)
    spawn { stub.listen unless stub.closed? }

    begin
      env = {
        "DRAR_API_URL"      => "http://#{address.address}:#{address.port}",
        "DRAR_ACCESS_TOKEN" => "some-token",
      }
      unrelated = %w[UNRELATED-NULL UNRELATED-MISSING UNRELATED-NESTED UNRELATED-ID]
      ["text", "json", "markdown"].each do |output_format|
        calls.clear
        args = ["fulfillment-requests", "get", "2100"]
        args << "--format=#{output_format}" unless output_format == "text"
        code, output, error = run_cli(args, env)

        assert_equal 0, code, output_format
        assert_empty error, output_format
        list_call = calls.find { |(path, _)| path == "/api/fulfillment_reports" }
        refute_nil list_call, output_format
        assert_equal "2100", URI::Params.parse(list_call.not_nil![1])["fulfillment_request_id"], output_format
        unrelated.each { |marker| refute_includes output, marker, output_format }

        case output_format
        when "text"
          body = section(output, "fulfillment_reports")
          refute_nil body, "missing fulfillment_reports section:\n#{output}"
          reports = parse_fulfillment_reports_text(body.not_nil!)
          assert_equal ["602", "605"], reports.map(&.[:fields]["id"]), output_format
          assert_includes output, "MATCH-TOP"
          assert_includes output, "MATCH-NESTED"
          assert_includes output, "20450000000602"
        when "json"
          entries = JSON.parse(output)["fulfillment_reports"].as_a
          ids = entries.map { |entry| JSON.parse(entry.as_s)["id"].to_s }
          assert_equal ["602", "605"], ids, output_format
        when "markdown"
          lines = output.chomp.split("\n")
          base_headings = markdown_table_cells(lines[0])
          summary = markdown_table_cells(lines[2])[base_headings.index("fulfillment_reports").not_nil!]
          assert_includes summary, "MATCH-TOP"
          assert_includes summary, "MATCH-NESTED"
          heading_index = lines.index("## fulfillment_reports")
          refute_nil heading_index
          table_lines = lines[(heading_index.not_nil! + 1)..].select(&.starts_with?("|"))
          assert table_lines.any? { |line| line.includes?("602") && line.includes?("MATCH-TOP") }
          assert table_lines.any? { |line| line.includes?("605") && line.includes?("MATCH-NESTED") }
        end
      end
    ensure
      stub.close
    end
  end

  def test_get_omits_related_reports_when_fetched_list_is_empty
    calls = [] of Tuple(String, String)
    stub = HTTP::Server.new do |context|
      path = context.request.path
      query = context.request.query || ""
      calls << {path, query}
      context.response.content_type = "application/json"
      if path == "/api/fulfillment_reports"
        context.response.print(%({"total_pages":0,"total_count":0,"results":[]}))
      else
        context.response.print(%({"id": 2005, "state": "approved", "request": {"id": 1, "product": {"name_uk": "Patch"}}, "reserved": 4, "printed": 2, "shipped": 1, "created_at": "2026-11-30T10:00:00Z", "updated_at": "2026-11-30T10:00:00Z"}))
      end
    end
    address = stub.bind_tcp("127.0.0.1", 0)
    spawn { stub.listen unless stub.closed? }

    begin
      env = {
        "DRAR_API_URL"      => "http://#{address.address}:#{address.port}",
        "DRAR_ACCESS_TOKEN" => "some-token",
      }
      ["text", "json", "markdown"].each do |output_format|
        calls.clear
        args = ["fulfillment-requests", "get", "2005"]
        args << "--format=#{output_format}" unless output_format == "text"
        code, output, error = run_cli(args, env)

        assert_equal 0, code, output_format
        assert_empty error, output_format
        assert_nil section(output, "fulfillment_reports"), output_format
        refute_includes output, "fulfillment_reports", output_format
        refute_includes output, "OTHER", output_format
        if output_format == "json"
          refute JSON.parse(output).as_h.has_key?("fulfillment_reports")
        end
        if output_format == "markdown"
          refute_includes markdown_table_cells(output.chomp.split("\n").first), "fulfillment_reports"
        end
        list_call = calls.find { |(path, _)| path == "/api/fulfillment_reports" }
        refute_nil list_call, "#{output_format} did not fetch related reports"
        assert_equal "2005", URI::Params.parse(list_call.not_nil![1])["fulfillment_request_id"]
      end
    ensure
      stub.close
    end
  end

  def test_get_treats_embedded_fulfillment_reports_as_authoritative_without_list_call
    [
      %("fulfillment_reports": []),
      %("fulfillment_reports": null),
    ].each_with_index do |extra, index|
      with_server do |server|
        request_id = 2003 + index
        seed_fulfillment_request_with_request(server, request_id, %({"id": 1, "product": {"name_uk": "Patch"}}), extra)
        server.fulfillment_report_records.clear
        server.fulfillment_report_records << JSON.parse(<<-JSON)
          {"id": #{800 + index}, "fulfillment_request_id": #{request_id}, "code": "UNEXPECTED", "quantity_sent": 1, "created_at": "2026-12-23T15:07:35Z"}
          JSON

        ["text", "json", "markdown"].each do |output_format|
          args = ["fulfillment-requests", "get", request_id.to_s]
          args << "--format=#{output_format}" unless output_format == "text"
          code, output, error = run_cli(args, api_env(server))

          assert_equal 0, code, extra
          assert_empty error, extra
          refute_includes output, "fulfillment_reports", extra
          refute_includes output, "UNEXPECTED", extra
        end
        assert_equal 0, server.calls.count { |call| call.path == "/api/fulfillment_reports" }
      end
    end
  end

  def test_get_omits_malformed_or_empty_embedded_fulfillment_reports_in_all_formats
    [
      {"empty-object", %("fulfillment_reports": [{}])},
      {"null-entry", %("fulfillment_reports": [null])},
      {"blank-field", %("fulfillment_reports": [{"foo": ""}])},
    ].each_with_index do |(label, extra), index|
      with_server do |server|
        request_id = 2110 + index
        seed_fulfillment_request_with_request(server, request_id, %({"id": 1, "product": {"name_uk": "Patch"}}), extra)

        ["text", "json", "markdown"].each do |output_format|
          args = ["fulfillment-requests", "get", request_id.to_s]
          args << "--format=#{output_format}" unless output_format == "text"
          code, output, error = run_cli(args, api_env(server))

          assert_equal 0, code, "#{label} #{output_format}"
          assert_empty error, "#{label} #{output_format}"
          assert_no_fulfillment_reports_output(output, output_format, "#{label} #{output_format}")
          assert_includes output, "Patch", "#{label} #{output_format}"
        end
      end
    end
  end

  def test_get_omits_malformed_or_empty_fetched_fulfillment_reports_in_all_formats
    calls = [] of Tuple(String, String)
    page = <<-JSON
      {"total_pages":1,"total_count":2,"results":[{},{"fulfillment_request":{"id":2120},"code":"","quality":null,"foo":""}]}
      JSON
    stub = HTTP::Server.new do |context|
      path = context.request.path
      query = context.request.query || ""
      calls << {path, query}
      context.response.content_type = "application/json"
      if path == "/api/fulfillment_reports"
        context.response.print(page)
      else
        context.response.print(%({"id": 2120, "state": "approved", "request": {"id": 1, "product": {"name_uk": "Patch"}}, "reserved": 4, "printed": 2, "shipped": 1, "created_at": "2026-11-30T10:00:00Z", "updated_at": "2026-11-30T10:00:00Z"}))
      end
    end
    address = stub.bind_tcp("127.0.0.1", 0)
    spawn { stub.listen unless stub.closed? }

    begin
      env = {
        "DRAR_API_URL"      => "http://#{address.address}:#{address.port}",
        "DRAR_ACCESS_TOKEN" => "some-token",
      }
      ["text", "json", "markdown"].each do |output_format|
        args = ["fulfillment-requests", "get", "2120"]
        args << "--format=#{output_format}" unless output_format == "text"
        code, output, error = run_cli(args, env)

        assert_equal 0, code, output_format
        assert_empty error, output_format
        assert_no_fulfillment_reports_output(output, output_format, output_format)
        assert_includes output, "Patch", output_format
      end
      assert_equal 3, calls.count { |(path, _)| path == "/api/fulfillment_reports" }
      calls.each do |(path, query)|
        next unless path == "/api/fulfillment_reports"
        assert_equal "2120", URI::Params.parse(query)["fulfillment_request_id"]
      end
    ensure
      stub.close
    end
  end

  def test_get_plain_and_color_fulfillment_reports_text_are_consistent
    with_server do |server|
      request_id = 2007
      seed_fulfillment_request_with_request(server, request_id, %({"id": 1, "product": {"name_uk": "Patch"}}), %("fulfillment_reports": #{sample_fulfillment_reports_json}))

      code, plain, error = run_cli(["fulfillment-requests", "get", request_id.to_s, "--no-color"], api_env(server))
      assert_equal 0, code
      assert_empty error
      refute_includes plain, "\e["

      code, colored, error = run_cli(["fulfillment-requests", "get", request_id.to_s, "--color"], api_env(server))
      assert_equal 0, code
      assert_empty error
      assert_includes colored, "\e["
      assert_equal plain, colored.gsub(/\e\[[0-9;]*m/, "")
      body = section(plain, "fulfillment_reports")
      refute_nil body
      reports = parse_fulfillment_reports_text(body.not_nil!)
      assert_equal 1, reports.size
      assert_equal "729031", reports.first[:fields]["id"]
      assert_equal "DA261223150735449", reports.first[:fields]["code"]
      assert_equal 2, reports.first[:tracking].size
    end
  end

  def test_get_reuses_cached_fulfillment_reports_between_runs
    with_server do |server|
      request_id = 2006
      seed_fulfillment_request_with_request(server, request_id, %({"id": 1, "product": {"name_uk": "Patch"}}))
      server.fulfillment_report_records.clear
      server.fulfillment_report_records << JSON.parse(<<-JSON)
        {"id": 820, "fulfillment_request_id": 2006, "code": "DA-CACHED", "quantity_sent": 1, "created_at": "2026-12-23T15:07:35Z"}
        JSON
      headers = HTTP::Headers.new
      headers["Cache-Control"] = "max-age=60"
      headers["Vary"] = "origin"
      server.path_headers["/api/fulfillment_reports"] = headers

      2.times do
        code, output, error = run_cli(["fulfillment-requests", "get", request_id.to_s], api_env(server))
        assert_equal 0, code
        assert_empty error
        assert_includes output, "DA-CACHED"
        body = section(output, "fulfillment_reports")
        refute_nil body
        assert_equal "820", parse_fulfillment_reports_text(body.not_nil!).first.not_nil![:fields]["id"]
      end

      assert_equal 1, server.calls.count { |call| call.path == "/api/fulfillment_reports" }
    end
  end

  def test_get_treats_fulfillment_reports_list_client_errors_as_no_reports
    [
      {HTTP::Status::NOT_FOUND, %({"success":false,"error":{"code":"not_found","message":"Not Found"}})},
      {HTTP::Status::UNPROCESSABLE_ENTITY, %({"success":false,"error":{"code":"invalid","message":"Invalid"}})},
    ].each_with_index do |(status, failure_body), index|
      with_server do |server|
        request_id = 2015 + index
        seed_fulfillment_request_with_request(server, request_id, %({"id": 1, "product": {"name_uk": "Patch"}}))
        server.fulfillment_report_records.clear
        server.fulfillment_report_records << JSON.parse(<<-JSON)
          {"id": #{830 + index}, "fulfillment_request_id": #{request_id}, "code": "HIDDEN", "quantity_sent": 1, "created_at": "2026-12-23T15:07:35Z"}
          JSON
        server.path_failures["/api/fulfillment_reports"] = {status, failure_body}

        code, output, error = run_cli(["fulfillment-requests", "get", request_id.to_s], api_env(server))
        assert_equal 0, code, status.to_s
        assert_empty error, status.to_s
        refute_includes output, "fulfillment_reports", status.to_s
        refute_includes output, "HIDDEN", status.to_s

        code, output, error = run_cli(["fulfillment-requests", "get", request_id.to_s, "--format=json"], api_env(server))
        parsed = JSON.parse(output)
        assert_equal 0, code, status.to_s
        assert_empty error, status.to_s
        refute parsed.as_h.has_key?("fulfillment_reports")
        refute_includes output, "HIDDEN", status.to_s
        assert_equal 2, server.calls.count { |call| call.path == "/api/fulfillment_reports" }
      end
    end
  end

  def test_get_exits_four_when_fulfillment_reports_list_is_unauthorized
    with_server do |server|
      request_id = 2020
      seed_fulfillment_request_with_request(server, request_id, %({"id": 1, "product": {"name_uk": "Patch"}}))
      server.fulfillment_report_records.clear
      server.fulfillment_report_records << JSON.parse(<<-JSON)
        {"id": 840, "fulfillment_request_id": 2020, "code": "HIDDEN", "quantity_sent": 1, "created_at": "2026-12-23T15:07:35Z"}
        JSON
      server.path_failures["/api/fulfillment_reports"] = {HTTP::Status::UNAUTHORIZED, %({"error":"unauthorized"})}

      code, output, error = run_cli(["fulfillment-requests", "get", request_id.to_s], api_env(server))

      assert_equal 4, code
      assert_empty output
      assert_includes error, "refused the credentials"
      assert_includes error, server.api_url
      assert_includes error, "drarctl auth login"
      refute_includes error, "the server rejected these values"
    end
  end

  def test_get_fails_when_fulfillment_reports_list_returns_500
    with_server do |server|
      request_id = 2021
      seed_fulfillment_request_with_request(server, request_id, %({"id": 1, "product": {"name_uk": "Patch"}}))
      server.fulfillment_report_records.clear
      server.fulfillment_report_records << JSON.parse(<<-JSON)
        {"id": 841, "fulfillment_request_id": 2021, "code": "HIDDEN", "quantity_sent": 1, "created_at": "2026-12-23T15:07:35Z"}
        JSON
      server.path_failures["/api/fulfillment_reports"] = {HTTP::Status::INTERNAL_SERVER_ERROR, %({"error":"boom"})}

      code, output, error = run_cli(["fulfillment-requests", "get", request_id.to_s], api_env(server))

      assert_equal 1, code
      assert_empty output
      refute_empty error
      assert_includes error, "boom"
    end
  end

  def test_update_cancel_and_archive_include_related_fulfillment_reports
    [
      {"update", "accepted"},
      {"cancel", "accepted"},
      {"archive", "accepted"},
    ].each_with_index do |(action, state), index|
      ["text", "json", "markdown"].each do |output_format|
        with_server do |server|
          request_id = 2030 + index
          seed_fulfillment_request_with_request(server, request_id, %({"id": 1, "product": {"name_uk": "Patch"}}), state: state)
          server.fulfillment_report_records.clear
          server.fulfillment_report_records << JSON.parse(<<-JSON)
            {"id": #{900 + index}, "fulfillment_request": {"id": #{request_id}}, "code": "DA-REL-#{index}", "quality": "perfect", "quantity_sent": 3, "ttn": "2045000000#{index}", "ttn_status": "registered", "shipping_method": "np", "created_at": "2026-12-23T15:07:35Z"}
            JSON
          base_args = action == "update" ? ["fulfillment-requests", "update", request_id.to_s, "--reserved=5"] : ["fulfillment-requests", action, request_id.to_s]
          args = output_format == "text" ? base_args : base_args + ["--format=#{output_format}"]

          code, output, error = run_cli(args, api_env(server))
          assert_equal 0, code, "#{action} #{output_format}"
          assert_empty error, "#{action} #{output_format}"
          report_call = server.calls.find { |call| call.path == "/api/fulfillment_reports" }
          refute_nil report_call, "#{action} #{output_format}"
          assert_equal request_id.to_s, URI::Params.parse(report_call.not_nil!.query || "")["fulfillment_request_id"]

          case output_format
          when "text"
            body = section(output, "fulfillment_reports")
            refute_nil body, "#{action} output is missing related reports:\n#{output}"
            assert body.not_nil!.any?(&.includes?("DA-REL-#{index}")), output
          when "json"
            parsed = JSON.parse(output)
            assert parsed.as_h.has_key?("fulfillment_reports"), "#{action} JSON is missing related reports:\n#{output}"
            assert_includes output, "DA-REL-#{index}"
          when "markdown"
            assert_includes output, "## fulfillment_reports", action
            assert_includes output, "DA-REL-#{index}", action
            refute_includes output, %({"id":)
          end
        end
      end
    end
  end

  def test_create_omits_related_fulfillment_reports_when_there_are_none
    with_server do |server|
      server.fulfillment_report_records.clear
      base_args = ["fulfillment-requests", "create", "--request-id=1", "--reserved=5"]

      code, output, error = run_cli(base_args, api_env(server))
      assert_equal 0, code
      assert_empty error
      refute_includes output, "fulfillment_reports"

      code, output, error = run_cli(base_args + ["--format=json"], api_env(server))
      parsed = JSON.parse(output)
      assert_equal 0, code
      assert_empty error
      refute parsed.as_h.has_key?("fulfillment_reports")
      refute_includes output, "fulfillment_reports"

      code, output, error = run_cli(base_args + ["--format=markdown"], api_env(server))
      assert_equal 0, code
      assert_empty error
      refute_includes output, "fulfillment_reports"

      assert_equal 0, server.calls.count { |call| call.path == "/api/fulfillment_reports" }
    end
  end

  def test_update_keeps_fulfillment_reports_section_and_json_data
    with_server do |server|
      seed_fulfillment_request_with_request(server, 1075, %({"id": 1, "product": {"name_uk": "Patch"}}), %("fulfillment_reports": #{sample_fulfillment_reports_json("20450000999999")}))

      code, output, error = run_cli(["fulfillment-requests", "update", "1075", "--reserved=5"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "reserved    5"
      body = section(output, "fulfillment_reports")
      refute_nil body, "missing fulfillment_reports section:\n#{output}"
      lines = body.not_nil!
      assert lines.any?(&.includes?("DA261223150735449")), "missing report code:\n#{output}"
      assert lines.any?(&.includes?("20450000999999")), "missing report ttn:\n#{output}"
      assert lines.any?(&.includes?("UA123456")), "missing tracking number:\n#{output}"
      refute lines.any?(&.includes?("{"))

      code, output, error = run_cli(["fulfillment-requests", "update", "1075", "--reserved=6", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert_equal "6", parsed["reserved"].as_s
      assert parsed.as_h.has_key?("fulfillment_reports")
      assert_includes output, "20450000999999"
      assert_includes output, "20450000000001"
      assert_includes output, "UA123456"
    end
  end

  def test_get_falls_back_to_nested_quality_check_when_top_level_is_null_or_blank
    cases = [
      {top: %("quality_check_passed": null), nested: false, expected_lines: ["  not passed"], json_value: "false"},
      {top: %("quality_check_passed": ""), nested: false, expected_lines: ["  not passed"], json_value: "false"},
      {top: %("quality_check_passed": null), nested: true, expected_lines: ["  passed"], json_value: "true"},
      {top: %("quality_check_passed": ""), nested: true, expected_lines: ["  passed"], json_value: "true"},
    ]

    cases.each_with_index do |entry, index|
      with_server do |server|
        id = 1080 + index
        request_json = %({"id": 1, "quality_check_passed": #{entry[:nested]}, "product": {"name_uk": "Patch"}})
        seed_fulfillment_request_with_request(server, id, request_json, entry[:top])

        code, output, error = run_cli(["fulfillment-requests", "get", "#{id}"], api_env(server))

        assert_equal 0, code, entry[:top]
        assert_empty error, entry[:top]
        refute_includes output, "quality_check_passed", entry[:top]
        assert_equal entry[:expected_lines], section(output, "quality_check"), entry[:top]

        code, output, error = run_cli(["fulfillment-requests", "get", "#{id}", "--format=json"], api_env(server))
        parsed = JSON.parse(output)

        assert_equal 0, code, entry[:top]
        assert_empty error, entry[:top]
        assert_equal entry[:json_value], parsed["quality_check_passed"].as_s, entry[:top]

        code, output, error = run_cli(["fulfillment-requests", "get", "#{id}", "--format=markdown"], api_env(server))
        lines = output.lines
        headings = lines[0].split('|')[1...-1].map(&.strip)
        cells = lines[2].split('|')[1...-1].map(&.strip)

        assert_equal 0, code, entry[:top]
        assert_empty error, entry[:top]
        assert_equal entry[:json_value], cells[headings.index("quality_check_passed").not_nil!], entry[:top]
      end
    end
  end

  def test_get_fails_when_print_spec_fetch_returns_500
    with_server do |server|
      seed_fulfillment_request_with_request(server, 1083, %({"id": 77, "type": "print", "product": {"name_uk": "Patch"}}))
      server.path_failures["/api/requests/77/print_specs"] = {HTTP::Status::INTERNAL_SERVER_ERROR, %({"error":"boom"})}

      code, output, error = run_cli(["fulfillment-requests", "get", "1083"], api_env(server))

      assert_equal 1, code
      assert_empty output
      refute_empty error
      assert_includes error, "boom"
    end
  end

  def test_get_exits_four_when_print_spec_fetch_is_unauthorized
    with_server do |server|
      seed_fulfillment_request_with_request(server, 1084, %({"id": 77, "type": "print", "product": {"name_uk": "Patch"}}))
      server.path_failures["/api/requests/77/print_specs"] = {HTTP::Status::UNAUTHORIZED, %({"error":"unauthorized"})}

      code, output, error = run_cli(["fulfillment-requests", "get", "1084"], api_env(server))

      assert_equal 4, code
      assert_empty output
      assert_includes error, "refused the credentials"
      assert_includes error, server.api_url
      assert_includes error, "drarctl auth login"
      refute_includes error, "the server rejected these values"
    end
  end

  def test_get_text_formats_epoch_timestamps_in_fulfillment_reports_and_tracking_entries
    with_server do |server|
      reports = %("fulfillment_reports": [{"id": 729031, "code": "DA261223150735449", "created_at": 1700000000, "tracking_entries": [{"provider": "np", "number": "20450000000001", "created_at": 1700000001}]}])
      seed_fulfillment_request_with_request(server, 1085, %({"id": 1, "product": {"name_uk": "Patch"}}), reports)

      code, output, error = run_cli(["fulfillment-requests", "get", "1085"], api_env(server))

      assert_equal 0, code
      assert_empty error
      body = section(output, "fulfillment_reports")
      refute_nil body, "missing fulfillment_reports section:\n#{output}"
      reports = parse_fulfillment_reports_text(body.not_nil!)
      assert_equal 1, reports.size
      report = reports.first
      assert_equal "2023-11-14T22:13:20Z", report[:fields]["created_at"]
      assert_equal "2023-11-14T22:13:21Z", report[:tracking].first["created_at"]
      assert_equal "729031", report[:fields]["id"]
      assert_equal "20450000000001", report[:tracking].first["number"]
      refute_includes output, "1700000000"
      refute_includes output, "1700000001"
      refute body.not_nil!.any?(&.includes?("{"))

      code, output, error = run_cli(["fulfillment-requests", "get", "1085", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert parsed.as_h.has_key?("fulfillment_reports")
      assert_includes output, "20450000000001"
      assert(output.includes?("1700000000") || output.includes?("2023-11-14T22:13:20Z"))
      assert(output.includes?("1700000001") || output.includes?("2023-11-14T22:13:21Z"))

      code, output, error = run_cli(["fulfillment-requests", "get", "1085", "--format=markdown"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "fulfillment_reports"
      assert_includes output, "20450000000001"
      assert(output.includes?("1700000000") || output.includes?("2023-11-14T22:13:20Z"))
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
      refute parsed.as_h.has_key?("options")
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
    ["0", "-1", "abc", "1.5"].each do |id|
      with_server do |server|
        code, output, error = run_cli(["fulfillment-requests", "get", "--", id], api_env(server))

        assert_equal 2, code
        assert_empty output
        assert_equal "drarctl: fulfillment-requests get id needs a positive number\n", error
        assert_empty server.calls
      end
    end
  end

  def test_get_accepts_an_id_larger_than_int32
    with_server do |server|
      record = JSON.parse(
        %({"id": 2147483648, "state": "approved", "request": {"id": 1, "product": {"name_uk": "Tourniquet"}}, "reserved": 1, "printed": 1, "shipped": 1, "created_at": "2026-11-30T10:00:00Z", "updated_at": "2026-11-30T10:00:00Z"}),
      )
      server.fulfillment_request_records << record

      code, output, error = run_cli(["fulfillment-requests", "get", "2147483648"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "2147483648"
      assert_equal "/api/fulfillment_requests/2147483648", server.calls.last.path
    end
  end

  def test_get_of_an_unknown_fulfillment_request_is_a_failure
    with_server do |server|
      code, output, error = run_cli(["fulfillment-requests", "get", "999"], api_env(server))

      assert_equal 1, code
      assert_empty output
      assert_match "unknown record", error
      refute_includes error, "manage:requests"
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

  # Asserts *args* fail as a create usage error with *message*, before signing
  # in or calling the API.
  private def assert_create_usage(args : Array(String), message : String) : Nil
    with_server do |server|
      code, output, error = run_cli(args, signed_out_env(server))

      assert_equal 2, code
      assert_empty output
      assert_equal "drarctl: #{message}\n", error
      assert_empty server.calls
    end
  end

  # Asserts *args* fail as a cancel usage error with *message*, before signing
  # in or calling the API.
  private def assert_cancel_usage(args : Array(String), message : String) : Nil
    with_server do |server|
      code, output, error = run_cli(args, signed_out_env(server))

      assert_equal 2, code
      assert_empty output
      assert_equal "drarctl: #{message}\n", error
      assert_empty server.calls
    end
  end

  def test_update_sends_each_flag_with_its_api_name_and_json_type
    cases = [
      {["--reserved=6"], "reserved", "6"},
      {["--printed=3"], "printed", "3"},
      {["--archived"], "archived", "true"},
      {["--archived=true"], "archived", "true"},
      {["--archived=false"], "archived", "false"},
      {["--time-to-print=90"], "time_to_print", "90"},
      {["--printer-model-id=10"], "printer_model_id", "10"},
      {["--touch"], "touch", "true"},
      {["--touch=true"], "touch", "true"},
      {["--touch=false"], "touch", "false"},
      {["--quality-check-comment=Looks good"], "quality_check_comment", %("Looks good")},
    ]
    cases.each do |flags, field, expected_json|
      with_server do |server|
        server.fulfillment_report_records.clear
        code, _output, error = run_cli(
          ["fulfillment-requests", "update", "10"] + flags,
          api_env(server),
        )

        assert_equal 0, code, flags.join(" ")
        assert_empty error, flags.join(" ")
        assert_equal 1, server.calls.size, flags.join(" ")

        call = server.calls.last
        assert_equal "PUT", call.method, flags.join(" ")
        assert_equal "/api/fulfillment_requests/10", call.path, flags.join(" ")
        body = JSON.parse(call.body.not_nil!)
        assert_equal [field], body.as_h.keys, flags.join(" ")
        assert_equal expected_json, body[field].to_json, flags.join(" ")
      end
    end
  end

  def test_update_sends_only_the_flags_it_was_given
    with_server do |server|
      server.fulfillment_report_records.clear
      code, output, error = run_cli(
        ["fulfillment-requests", "update", "10", "--reserved=6", "--archived=false"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal 1, server.calls.size
      body = JSON.parse(server.calls.last.body.not_nil!)
      assert_equal %w[archived reserved], body.as_h.keys.sort!
      assert_equal 6, body["reserved"].as_i
      assert_equal false, body["archived"].as_bool
      assert_equal "reserved    6", output.lines[6]
    end
  end

  def test_update_sends_all_provided_flags_in_one_put
    with_server do |server|
      server.fulfillment_report_records.clear
      code, _output, error = run_cli(
        [
          "fulfillment-requests", "update", "10",
          "--reserved=6",
          "--printed=3",
          "--archived=false",
          "--time-to-print=90",
          "--printer-model-id=10",
          "--touch=false",
          "--quality-check-comment=Looks good",
        ],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal 1, server.calls.size

      call = server.calls.last
      assert_equal "PUT", call.method
      assert_equal "/api/fulfillment_requests/10", call.path
      assert_equal "Bearer #{server.access_token}", call.headers["Authorization"]?
      body = JSON.parse(call.body.not_nil!)
      assert_equal %w[archived printed printer_model_id quality_check_comment reserved time_to_print touch], body.as_h.keys.sort!
      assert_equal 6, body["reserved"].as_i
      assert_equal 3, body["printed"].as_i
      assert_equal false, body["archived"].as_bool
      assert_equal 90, body["time_to_print"].as_i
      assert_equal 10, body["printer_model_id"].as_i
      assert_equal false, body["touch"].as_bool
      assert_equal "Looks good", body["quality_check_comment"].as_s
    end
  end

  def test_update_accepts_zero_for_numeric_quantity_flags
    {
      "--reserved=0"      => "reserved",
      "--printed=0"       => "printed",
      "--time-to-print=0" => "time_to_print",
    }.each do |flag, field|
      with_server do |server|
        server.fulfillment_report_records.clear
        code, _output, error = run_cli(
          ["fulfillment-requests", "update", "10", flag],
          api_env(server),
        )

        assert_equal 0, code, flag
        assert_empty error, flag
        body = JSON.parse(server.calls.last.body.not_nil!)
        assert_equal [field], body.as_h.keys, flag
        assert_equal "0", body[field].to_json, flag
      end
    end
  end

  def test_update_writes_the_curated_record_in_text
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-requests", "update", "10", "--reserved=6", "--printed=5"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal "PUT", server.calls.first.method
      assert_equal "/api/fulfillment_requests/10", server.calls.first.path
      report_call = server.calls.find { |call| call.path == "/api/fulfillment_reports" }
      refute_nil report_call
      assert_equal "10", URI::Params.parse(report_call.not_nil!.query || "")["fulfillment_request_id"]
      labels = output.lines.first(11).map(&.split(/\s+/, 2).first)
      assert_equal %w[id state request product variant options reserved printed shipped created_at updated_at], labels
      assert_equal "options     Тип: Стандарт", output.lines[5]
      assert_equal "reserved    6", output.lines[6]
      assert_equal "printed     5", output.lines[7]
      assert_equal "fulfillment_reports", output.lines[11]?.try(&.chomp)
      body = section(output, "fulfillment_reports")
      refute_nil body
      assert body.not_nil!.any?(&.includes?("20450000000000")), "missing related report:\n#{output}"
      assert_equal ["  passed"], section(output, "quality_check")
      refute_includes output, "quality_check_passed"

      get_code, get_output, get_error = run_cli(
        ["fulfillment-requests", "get", "10"],
        api_env(server),
      )
      assert_equal 0, get_code
      assert_empty get_error
      assert_equal get_output, output
    end
  end

  def test_update_in_json_is_one_curated_object_with_updated_values
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-requests", "update", "10", "--reserved=6", "--printed=5", "--format=json"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      parsed = JSON.parse(output)
      assert_equal %w[id state request product variant options reserved printed shipped created_at updated_at fulfillment_reports quality_check_passed], parsed.as_h.keys
      assert_equal "10", parsed["id"].as_s
      assert_equal "approved", parsed["state"].as_s
      assert_equal "1", parsed["request"].as_s
      assert_equal "Tourniquet", parsed["product"].as_s
      assert_equal "MEGA (Тип: Стандарт)", parsed["variant"].as_s
      assert_equal "Тип: Стандарт", parsed["options"].as_s
      assert_equal "6", parsed["reserved"].as_s
      assert_equal "5", parsed["printed"].as_s
      assert_equal "1", parsed["shipped"].as_s
      assert_equal "2026-11-30T10:00:00Z", parsed["created_at"].as_s
      assert_equal server.fulfillment_request_records.first["updated_at"].as_s, parsed["updated_at"].as_s
      assert_equal 1, parsed["fulfillment_reports"].as_a.size
      assert_equal 20, JSON.parse(parsed["fulfillment_reports"].as_a.first.as_s)["id"].as_i
      assert_equal "true", parsed["quality_check_passed"].as_s

      get_code, get_output, get_error = run_cli(
        ["fulfillment-requests", "get", "10", "--format=json"],
        api_env(server),
      )
      assert_equal 0, get_code
      assert_empty get_error
      assert_equal get_output, output
    end
  end

  def test_update_in_markdown_is_a_table_of_curated_fields
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-requests", "update", "10", "--reserved=6", "--printed=5", "--format=markdown"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      lines = output.chomp.split("\n")
      headings = markdown_table_cells(lines[0])
      cells = markdown_table_cells(lines[2])
      assert_includes output, "reserved | printed | shipped"
      assert_includes output, "|        6 |       5 |       1 |"
      assert_equal "quality_check_passed", headings.last
      assert_includes headings, "fulfillment_reports"
      assert_equal "true", cells[headings.index("quality_check_passed").not_nil!]
      assert_includes output, "## fulfillment_reports"
      assert_includes output, "20450000000000"

      get_code, get_output, get_error = run_cli(
        ["fulfillment-requests", "get", "10", "--format=markdown"],
        api_env(server),
      )
      assert_equal 0, get_code
      assert_empty get_error
      assert_equal get_output, output
    end
  end

  def test_update_preserves_and_displays_quality_check_passed_from_the_stored_record
    cases = [
      {format: "text", value: "true", expected: "  passed"},
      {format: "text", value: "false", expected: "  not passed"},
      {format: "json", value: "true", expected: "true"},
      {format: "json", value: "false", expected: "false"},
      {format: "markdown", value: "true", expected: "true"},
      {format: "markdown", value: "false", expected: "false"},
    ]

    cases.each_with_index do |entry, index|
      with_server do |server|
        id = 1200 + index
        seed_fulfillment_request_with_request(
          server,
          id,
          %({"id": 1, "product": {"name_uk": "Patch"}}),
          %("quality_check_passed": #{entry[:value]}),
        )

        args = ["fulfillment-requests", "update", "#{id}", "--reserved=5"]
        args << "--format=#{entry[:format]}" unless entry[:format] == "text"
        code, output, error = run_cli(args, api_env(server))

        assert_equal 0, code, entry[:format]
        assert_empty error, entry[:format]
        assert_equal entry[:value] == "true", server.fulfillment_request_records.first["quality_check_passed"].as_bool, entry[:format]
        case entry[:format]
        when "text"
          assert_equal [entry[:expected]], section(output, "quality_check"), entry[:format]
          refute_includes output, "quality_check_passed", entry[:format]
        when "json"
          parsed = JSON.parse(output)
          assert_equal entry[:expected], parsed["quality_check_passed"].as_s, entry[:format]
          assert_equal "5", parsed["reserved"].as_s, entry[:format]
        when "markdown"
          lines = output.chomp.split("\n")
          headings = lines[0].split('|')[1...-1].map(&.strip)
          cells = lines[2].split('|')[1...-1].map(&.strip)
          assert_equal entry[:expected], cells[headings.index("quality_check_passed").not_nil!], entry[:format]
        end
      end
    end
  end

  def test_update_omits_the_variant_when_the_request_has_none
    with_server do |server|
      server.fulfillment_request_records.clear
      server.fulfillment_request_records << JSON.parse(%({"id": 11, "state": "approved", "request": {"id": 2, "product": {"name": "Patch"}}, "reserved": 5, "printed": 3, "shipped": 0, "created_at": "2026-11-30T11:00:00Z", "updated_at": "2026-11-30T11:00:00Z"}))

      code, output, error = run_cli(
        ["fulfillment-requests", "update", "11", "--reserved=6", "--format=json"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      parsed = JSON.parse(output)
      assert_equal %w[id state request product reserved printed shipped created_at updated_at], parsed.as_h.keys
      assert_equal "6", parsed["reserved"].as_s
      assert_equal "Patch", parsed["product"].as_s
    end
  end

  def test_update_needs_at_least_one_field_before_the_api_call
    with_server do |server|
      code, output, error = run_cli(["fulfillment-requests", "update", "10"], api_env(server))

      assert_equal 2, code
      assert_empty output
      assert_includes error, "fulfillment-requests update needs at least one field"
      assert_empty server.calls
    end
  end

  def test_update_needs_one_argument
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-requests", "update", "--reserved=6"],
        api_env(server),
      )

      assert_equal 2, code
      assert_empty output
      assert_includes error, "fulfillment-requests update needs one argument"
      assert_empty server.calls
    end
  end

  def test_update_takes_one_argument
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-requests", "update", "10", "11", "--reserved=6"],
        api_env(server),
      )

      assert_equal 2, code
      assert_empty output
      assert_includes error, "fulfillment-requests update takes one argument"
      assert_empty server.calls
    end
  end

  def test_update_refuses_an_id_that_is_not_a_positive_number_before_the_api_call
    ["0", "-1", "abc", "1.5"].each do |id|
      with_server do |server|
        code, output, error = run_cli(
          ["fulfillment-requests", "update", "--reserved=6", "--", id],
          api_env(server),
        )

        assert_equal 2, code
        assert_empty output
        assert_equal "drarctl: fulfillment-requests update id needs a positive number\n", error
        assert_empty server.calls
      end
    end
  end

  def test_update_rejects_empty_values_before_the_api_call
    {
      "--reserved="              => "--reserved needs a value",
      "--printed="               => "--printed needs a value",
      "--time-to-print="         => "--time-to-print needs a value",
      "--printer-model-id="      => "--printer-model-id needs a value",
      "--quality-check-comment=" => "--quality-check-comment needs a value",
    }.each do |flag, message|
      assert_update_usage(["fulfillment-requests", "update", "10", flag], message)
    end
  end

  def test_update_accepts_zero_and_positive_int32_values_for_quantities
    {
      "reserved"      => "reserved",
      "printed"       => "printed",
      "time-to-print" => "time_to_print",
    }.each do |flag, field|
      ["0", "1", "2147483647"].each do |value|
        with_server do |server|
          server.fulfillment_report_records.clear
          code, _output, error = run_cli(
            ["fulfillment-requests", "update", "10", "--#{flag}=#{value}"],
            api_env(server),
          )

          assert_equal 0, code, "--#{flag}=#{value}"
          assert_empty error, "--#{flag}=#{value}"
          body = JSON.parse(server.calls.last.body.not_nil!)
          assert_equal [field], body.as_h.keys, "--#{flag}=#{value}"
          assert_equal value, body[field].to_json, "--#{flag}=#{value}"
        end
      end
    end
  end

  def test_update_rejects_invalid_quantities_before_the_api_call
    {
      "reserved"      => "--reserved needs a non-negative number",
      "printed"       => "--printed needs a non-negative number",
      "time-to-print" => "--time-to-print needs a non-negative number",
    }.each do |flag, message|
      ["-1", "abc", "1.5", "2147483648"].each do |value|
        assert_update_usage(["fulfillment-requests", "update", "10", "--#{flag}=#{value}"], message)
      end
    end
  end

  def test_update_accepts_positive_printer_model_ids_up_to_int64
    ["1", "10", "9223372036854775807"].each do |value|
      with_server do |server|
        server.fulfillment_report_records.clear
        code, _output, error = run_cli(
          ["fulfillment-requests", "update", "10", "--printer-model-id=#{value}"],
          api_env(server),
        )

        assert_equal 0, code, value
        assert_empty error, value
        body = JSON.parse(server.calls.last.body.not_nil!)
        assert_equal ["printer_model_id"], body.as_h.keys
        assert_equal value, body["printer_model_id"].to_json
      end
    end
  end

  def test_update_rejects_invalid_printer_model_ids_before_the_api_call
    ["0", "-1", "abc", "1.5", "9223372036854775808"].each do |value|
      assert_update_usage(
        ["fulfillment-requests", "update", "10", "--printer-model-id=#{value}"],
        "--printer-model-id needs a positive number",
      )
    end
  end

  def test_update_rejects_invalid_boolean_values_before_the_api_call
    ["maybe", "yes", "1"].each do |value|
      assert_update_usage(
        ["fulfillment-requests", "update", "10", "--archived=#{value}"],
        "--archived must be true or false",
      )
      assert_update_usage(
        ["fulfillment-requests", "update", "10", "--touch=#{value}"],
        "--touch must be true or false",
      )
    end
  end

  def test_update_rejects_a_quality_check_comment_longer_than_2000_characters_before_the_api_call
    with_server do |server|
      comment = "a" * 2001
      code, output, error = run_cli(
        ["fulfillment-requests", "update", "10", "--quality-check-comment=#{comment}"],
        api_env(server),
      )

      assert_equal 2, code
      assert_empty output
      assert_equal "drarctl: --quality-check-comment is too long (maximum 2000 characters)\n", error
      assert_empty server.calls
    end
  end

  def test_update_accepts_a_quality_check_comment_of_2000_characters
    with_server do |server|
      server.fulfillment_report_records.clear
      comment = "a" * 2000
      code, _output, error = run_cli(
        ["fulfillment-requests", "update", "10", "--quality-check-comment=#{comment}"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      body = JSON.parse(server.calls.last.body.not_nil!)
      assert_equal comment, body["quality_check_comment"].as_s
    end
  end

  def test_update_maps_model_alias_fields_to_the_update_flags
    body = <<-JSON
      {"success":false,"error":{"fields":{"reserved_quantity":[{"code":"greater_than_or_equal_to","message":"must be greater than or equal to 0"}],"fullfilled_quantity":[{"code":"greater_than_or_equal_to","message":"must be greater than or equal to 0"}]}}}
      JSON
    with_json_stub(body, HTTP::Status::UNPROCESSABLE_ENTITY) do |url|
      env = {"DRAR_API_URL" => url, "DRAR_ACCESS_TOKEN" => "some-token"}
      code, output, error = run_cli(
        ["fulfillment-requests", "update", "10", "--reserved=6", "--printed=3"],
        env,
      )

      assert_equal 1, code
      assert_empty output
      assert_equal(
        "drarctl: fulfillment-requests update: the server rejected these values\n" \
        "* --reserved=6 (reserved_quantity): must be greater than or equal to 0\n" \
        "* --printed=3 (fullfilled_quantity): must be greater than or equal to 0\n",
        error,
      )
    end
  end

  def test_update_maps_api_fields_to_the_update_flags
    body = <<-JSON
      {"success":false,"error":{"fields":{"reserved":[{"code":"invalid","message":"is not a number"}],"printed":[{"code":"invalid","message":"is not a number"}],"archived":[{"code":"invalid","message":"is not valid"}],"time_to_print":[{"code":"invalid","message":"is not a number"}],"printer_model_id":[{"code":"invalid","message":"is not a number"}],"touch":[{"code":"invalid","message":"is not valid"}],"quality_check_comment":[{"code":"too_long","message":"is too long (maximum is 2000 characters)"}]}}}
      JSON
    args = [
      "fulfillment-requests", "update", "10",
      "--reserved=6",
      "--printed=3",
      "--archived=false",
      "--time-to-print=90",
      "--printer-model-id=10",
      "--touch=false",
      "--quality-check-comment=Looks good",
    ]
    with_json_stub(body, HTTP::Status::UNPROCESSABLE_ENTITY) do |url|
      env = {"DRAR_API_URL" => url, "DRAR_ACCESS_TOKEN" => "some-token"}
      code, output, error = run_cli(args, env)

      assert_equal 1, code
      assert_empty output
      assert_equal(
        "drarctl: fulfillment-requests update: the server rejected these values\n" \
        "* --reserved=6: is not a number\n" \
        "* --printed=3: is not a number\n" \
        "* --archived=false: is not valid\n" \
        "* --time-to-print=90: is not a number\n" \
        "* --printer-model-id=10: is not a number\n" \
        "* --touch=false: is not valid\n" \
        "* --quality-check-comment=Looks good: is too long (maximum is 2000 characters)\n",
        error,
      )
    end
  end

  def test_update_without_credentials_exits_four
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-requests", "update", "10", "--reserved=6"],
        signed_out_env(server),
      )

      assert_equal 4, code
      assert_empty output
      assert_match "not signed in", error
    end
  end

  def test_update_with_a_refused_token_exits_four
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-requests", "update", "10", "--reserved=6"],
        api_env(server, "not-the-token"),
      )

      assert_equal 4, code
      assert_empty output
      assert_match "refused the credentials", error
      assert_includes error, server.api_url
    end
  end

  def test_update_of_an_unknown_fulfillment_request_is_a_failure
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-requests", "update", "999", "--reserved=6"],
        api_env(server),
      )

      assert_equal 1, code
      assert_empty output
      assert_match "unknown record", error
      assert_includes error, "manage:requests"
      assert_equal "/api/fulfillment_requests/999", server.calls.last.path
    end
  end

  def test_update_404_explains_the_missing_record_and_the_write_scope
    with_server do |server|
      server.path_failures["/api/fulfillment_requests/10"] = {HTTP::Status::NOT_FOUND, %({"success":false,"error":{"code":"not_found","message":"Not Found"}})}

      code, output, error = run_cli(
        ["fulfillment-requests", "update", "10", "--reserved=10"],
        api_env(server),
      )

      assert_equal 1, code
      assert_empty output
      assert_includes error, "Not Found"
      assert_includes error, "manage:requests"
      assert_includes error, "drarctl auth login"
      refute_includes error, server.access_token
    end
  end

  def test_update_of_a_cancelled_fulfillment_request_applies_only_archived
    with_server do |server|
      server.fulfillment_report_records.clear
      server.fulfillment_request_records.clear
      server.fulfillment_request_records << JSON.parse(%({"id": 10, "state": "cancelled", "request": {"id": 1}, "archived": false, "reserved": 4, "printed": 2, "shipped": 1, "created_at": "2026-11-30T10:00:00Z", "updated_at": "2026-11-30T10:00:00Z"}))

      code, _output, error = run_cli(
        ["fulfillment-requests", "update", "10", "--reserved=9", "--archived"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      call = server.calls.last
      assert_equal "PUT", call.method
      assert_equal "/api/fulfillment_requests/10", call.path
      body = JSON.parse(call.body.not_nil!)
      assert_equal %w[archived reserved], body.as_h.keys.sort!
      assert_equal 9, body["reserved"].as_i
      assert_equal true, body["archived"].as_bool
      stored = server.fulfillment_request_records.first
      assert_equal 4, stored["reserved"].as_i
      assert_equal true, stored["archived"].as_bool
    end
  end

  def test_update_help_names_the_argument_summary_and_all_flags
    code, output, error = run_cli(["fulfillment-requests", "update", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "Usage: drarctl fulfillment-requests update <id> [flags]"
    assert_includes output, "Update a fulfillment request"
    [
      "--reserved",
      "--printed",
      "--archived",
      "--time-to-print",
      "--printer-model-id",
      "--touch",
      "--quality-check-comment",
    ].each do |flag|
      assert_includes output, flag
    end
  end

  def test_the_resource_help_lists_update
    code, output, error = run_cli(["fulfillment-requests", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "update:"
    assert_includes output, "Update a fulfillment request"
  end

  def test_the_program_help_and_resource_summary_mention_update
    code, output, error = run_cli(["--help"], no_env)

    assert_equal 0, code
    assert_empty error
    summary_line = output.lines.find(&.includes?("fulfillment-requests:"))
    assert summary_line, "the program help does not list fulfillment-requests"
    assert_match /update/i, summary_line.not_nil!

    code, output, error = run_cli(["fulfillment-requests", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    first_line = output.lines.find { |line| !line.strip.empty? }
    assert first_line, "the resource help has no summary line"
    assert_match /update/i, first_line.not_nil!
  end

  def test_the_default_scope_and_login_include_manage_requests
    assert_includes Drar::DEFAULT_SCOPE, "manage:requests"

    with_server do |server|
      code, _output, _error = run_cli(
        ["auth", "login", "--client-id=#{Drar::Fake::Server::CLIENT_ID}"],
        signed_out_env(server),
      )

      assert_equal 0, code

      call = server.calls.find { |candidate| candidate.path == "/api/oauth/device/code" }.not_nil!
      assert_includes call.form["scope"], "manage:requests"
    end
  end

  def test_create_sends_a_post_with_typed_fields
    with_server do |server|
      code, _output, error = run_cli(
        [
          "fulfillment-requests", "create",
          "--request-id=1",
          "--reserved=5",
          "--time-to-print=90",
          "--printer-id=7",
        ],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal 1, server.calls.size
      call = server.calls.last
      assert_equal "POST", call.method
      assert_equal "/api/fulfillment_requests", call.path
      assert_equal "Bearer #{server.access_token}", call.headers["Authorization"]?
      body = JSON.parse(call.body.not_nil!)
      assert_equal %w[printer_id request_id reserved_quantity time_to_print], body.as_h.keys.sort!
      assert_equal 1, body["request_id"].as_i
      assert_equal 5, body["reserved_quantity"].as_i
      assert_equal 90, body["time_to_print"].as_i
      assert_equal 7, body["printer_id"].as_i
    end
  end

  def test_create_sends_only_the_required_fields
    with_server do |server|
      code, _output, error = run_cli(
        ["fulfillment-requests", "create", "--request-id=1", "--reserved=5"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal 1, server.calls.size
      body = JSON.parse(server.calls.last.body.not_nil!)
      assert_equal %w[request_id reserved_quantity], body.as_h.keys.sort!
      assert_equal 1, body["request_id"].as_i
      assert_equal 5, body["reserved_quantity"].as_i
    end
  end

  def test_create_takes_no_arguments
    code, output, error = run_cli(["fulfillment-requests", "create", "10"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match "fulfillment-requests create takes no arguments", error
  end

  def test_create_rejects_reserved_quantity_as_an_unknown_flag_before_the_api_call
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-requests", "create", "--request-id=1", "--reserved-quantity=5"],
        signed_out_env(server),
      )

      assert_equal 2, code
      assert_empty output
      assert_equal "drarctl: unknown flag --reserved-quantity=5\n", error
      assert_empty server.calls
    end
  end

  def test_create_rejects_request_as_an_unknown_flag_before_the_api_call
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-requests", "create", "--request=1", "--reserved=5"],
        signed_out_env(server),
      )

      assert_equal 2, code
      assert_empty output
      assert_equal "drarctl: unknown flag --request=1\n", error
      assert_empty server.calls
    end
  end

  def test_create_rejects_printer_as_an_unknown_flag_before_the_api_call
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-requests", "create", "--request-id=1", "--reserved=5", "--printer=7"],
        signed_out_env(server),
      )

      assert_equal 2, code
      assert_empty output
      assert_equal "drarctl: unknown flag --printer=7\n", error
      assert_empty server.calls
    end
  end

  def test_create_needs_request_and_reserved_before_the_api_call
    assert_create_usage(
      ["fulfillment-requests", "create"],
      "fulfillment-requests create needs --request-id, --reserved",
    )
    assert_create_usage(
      ["fulfillment-requests", "create", "--reserved=5"],
      "fulfillment-requests create needs --request-id",
    )
    assert_create_usage(
      ["fulfillment-requests", "create", "--request-id=1"],
      "fulfillment-requests create needs --reserved",
    )
  end

  def test_create_rejects_empty_values_before_the_api_call
    assert_create_usage(
      ["fulfillment-requests", "create", "--request-id=", "--reserved=5"],
      "--request-id needs a value",
    )
    assert_create_usage(
      ["fulfillment-requests", "create", "--request-id=1", "--reserved="],
      "--reserved needs a value",
    )
    assert_create_usage(
      ["fulfillment-requests", "create", "--request-id=1", "--reserved=5", "--time-to-print="],
      "--time-to-print needs a value",
    )
    assert_create_usage(
      ["fulfillment-requests", "create", "--request-id=1", "--reserved=5", "--printer-id="],
      "--printer-id needs a value",
    )
  end

  def test_create_rejects_invalid_request_ids_before_the_api_call
    ["0", "-1", "abc", "1.5"].each do |value|
      assert_create_usage(
        ["fulfillment-requests", "create", "--request-id=#{value}", "--reserved=5"],
        "--request-id needs a positive number",
      )
    end
  end

  def test_create_rejects_invalid_reserved_quantities_before_the_api_call
    ["0", "-1", "abc", "1.5"].each do |value|
      assert_create_usage(
        ["fulfillment-requests", "create", "--request-id=1", "--reserved=#{value}"],
        "--reserved needs a positive number",
      )
    end
    ["100001", "200000"].each do |value|
      assert_create_usage(
        ["fulfillment-requests", "create", "--request-id=1", "--reserved=#{value}"],
        "--reserved must be at most 100000",
      )
    end
  end

  def test_create_rejects_invalid_time_to_print_before_the_api_call
    ["-1", "abc", "1.5", "2147483648"].each do |value|
      assert_create_usage(
        ["fulfillment-requests", "create", "--request-id=1", "--reserved=5", "--time-to-print=#{value}"],
        "--time-to-print needs a non-negative number",
      )
    end
  end

  def test_create_rejects_invalid_printer_ids_before_the_api_call
    ["0", "-1", "abc", "1.5", "9223372036854775808"].each do |value|
      assert_create_usage(
        ["fulfillment-requests", "create", "--request-id=1", "--reserved=5", "--printer-id=#{value}"],
        "--printer-id needs a positive number",
      )
    end
  end

  def test_create_accepts_the_reserved_and_numeric_bounds
    [
      {["--reserved=1", "--time-to-print=0", "--printer-id=1"], 1_i64, 0_i64, 1_i64},
      {["--reserved=100000", "--time-to-print=2147483647", "--printer-id=9223372036854775807"], 100000_i64, 2147483647_i64, 9223372036854775807_i64},
    ].each do |flags, reserved, time_to_print, printer_id|
      with_server do |server|
        code, _output, error = run_cli(
          ["fulfillment-requests", "create", "--request-id=1"] + flags,
          api_env(server),
        )

        assert_equal 0, code, flags.join(" ")
        assert_empty error, flags.join(" ")
        assert_equal 1, server.calls.size, flags.join(" ")
        body = JSON.parse(server.calls.last.body.not_nil!)
        assert_equal reserved, body["reserved_quantity"].as_i64, flags.join(" ")
        assert_equal time_to_print, body["time_to_print"].as_i64, flags.join(" ")
        assert_equal printer_id, body["printer_id"].as_i64, flags.join(" ")
      end
    end
  end

  def test_create_writes_the_curated_record_in_text
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-requests", "create", "--request-id=1", "--reserved=5"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal ["POST"], server.calls.map(&.method)
      assert_equal "/api/fulfillment_requests", server.calls.last.path
      refute server.calls.any? { |call| call.path == "/api/requests/1/print_specs" }

      stored = server.fulfillment_request_records.last
      created_at = stored["created_at"].as_s
      updated_at = stored["updated_at"].as_s
      Time.parse_rfc3339(created_at)
      Time.parse_rfc3339(updated_at)

      expected = <<-TEXT
        id          11
        state       application
        request     1
        product     Tourniquet
        reserved    5
        printed     0
        shipped     0
        created_at  #{created_at}
        updated_at  #{updated_at}
        TEXT
      lines = output.lines
      assert_equal expected.lines, lines.first(expected.lines.size)
      assert_equal [
        "  - name: Tourniquet",
        "    quantity: 4",
        "    print_details:",
        "  - name: Patch",
        "    quantity: 6",
        "    print_details:",
      ], section(output, "print_specs")
      print_specs_index = output.index("\nprint_specs\n")
      quality_index = output.index("\nquality_check\n")
      refute_nil print_specs_index
      refute_nil quality_index
      assert print_specs_index.not_nil! < quality_index.not_nil!
      assert_equal ["  not passed"], section(output, "quality_check")
      refute_includes output, "quality_check_passed"
    end
  end

  def test_create_in_json_is_one_curated_object
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-requests", "create", "--request-id=1", "--reserved=5", "--format=json"],
        api_env(server),
      )
      parsed = JSON.parse(output)
      stored = server.fulfillment_request_records.last
      created_at = stored["created_at"].as_s
      updated_at = stored["updated_at"].as_s
      Time.parse_rfc3339(created_at)
      Time.parse_rfc3339(updated_at)

      assert_equal 0, code
      assert_empty error
      keys = parsed.as_h.keys
      assert_equal %w[id state request product reserved printed shipped created_at updated_at print_specs quality_check_passed], keys
      assert_equal ["Tourniquet x 4", "Patch x 6"], parsed["print_specs"].as_a.map(&.as_s)
      assert_equal "11", parsed["id"].as_s
      assert_equal "application", parsed["state"].as_s
      assert_equal "1", parsed["request"].as_s
      assert_equal "Tourniquet", parsed["product"].as_s
      assert_equal "5", parsed["reserved"].as_s
      assert_equal "0", parsed["printed"].as_s
      assert_equal "0", parsed["shipped"].as_s
      assert_equal created_at, parsed["created_at"].as_s
      assert_equal updated_at, parsed["updated_at"].as_s
      assert_equal "false", parsed["quality_check_passed"].as_s
      refute server.calls.any? { |call| call.path == "/api/requests/1/print_specs" }
    end
  end

  def test_create_in_markdown_is_a_table_of_curated_fields
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-requests", "create", "--request-id=1", "--reserved=5", "--format=markdown"],
        api_env(server),
      )
      lines = output.chomp.split("\n")
      headings = lines[0].split("|")[1...-1].map(&.strip)
      cells = lines[2].split("|")[1...-1].map(&.strip)
      fields = {} of String => String
      headings.each_with_index { |heading, index| fields[heading] = cells[index] }

      assert_equal 0, code
      assert_empty error
      assert_equal 3, lines.size
      assert_equal %w[id state request product reserved printed shipped created_at updated_at print_specs quality_check_passed], headings
      assert_equal "11", fields["id"]
      assert_equal "application", fields["state"]
      assert_equal "1", fields["request"]
      assert_equal "Tourniquet", fields["product"]
      assert_equal "5", fields["reserved"]
      assert_equal "0", fields["printed"]
      assert_equal "0", fields["shipped"]
      assert_equal "Tourniquet x 4, Patch x 6", fields["print_specs"]
      assert_equal "false", fields["quality_check_passed"]
      refute_includes lines[0], "variant"
      refute server.calls.any? { |call| call.path == "/api/requests/1/print_specs" }

      get_code, get_output, get_error = run_cli(
        ["fulfillment-requests", "get", "11", "--format=markdown"],
        api_env(server),
      )
      assert_equal 0, get_code
      assert_empty get_error
      assert_equal get_output, output
    end
  end

  def test_create_maps_api_fields_to_the_create_flags
    body = <<-JSON
      {"success":false,"error":{"fields":{"request_id":[{"code":"presence","message":"is missing"}],"reserved_quantity":[{"code":"values","message":"does not have a valid value"}],"time_to_print":[{"code":"invalid","message":"is not a number"}],"printer_id":[{"code":"invalid","message":"is not a number"}]}}}
      JSON
    args = [
      "fulfillment-requests", "create",
      "--request-id=1",
      "--reserved=5",
      "--time-to-print=90",
      "--printer-id=7",
    ]
    with_json_stub(body, HTTP::Status::UNPROCESSABLE_ENTITY) do |url|
      env = {"DRAR_API_URL" => url, "DRAR_ACCESS_TOKEN" => "some-token"}
      code, output, error = run_cli(args, env)

      assert_equal 1, code
      assert_empty output
      assert_equal(
        "drarctl: fulfillment-requests create: the server rejected these values\n" \
        "* --request-id=1: is missing\n" \
        "* --reserved=5 (reserved_quantity): does not have a valid value\n" \
        "* --time-to-print=90: is not a number\n" \
        "* --printer-id=7: is not a number\n",
        error,
      )
      refute_includes error, "manage:requests"
      refute_includes error, "drarctl auth login"
    end
  end

  def test_create_without_credentials_exits_four
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-requests", "create", "--request-id=1", "--reserved=5"],
        signed_out_env(server),
      )

      assert_equal 4, code
      assert_empty output
      assert_match "not signed in", error
    end
  end

  def test_create_with_a_refused_token_exits_four
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-requests", "create", "--request-id=1", "--reserved=5"],
        api_env(server, "not-the-token"),
      )

      assert_equal 4, code
      assert_empty output
      assert_match "refused the credentials", error
      assert_includes error, server.api_url
    end
  end

  def test_create_of_an_unknown_request_is_a_failure
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-requests", "create", "--request-id=999", "--reserved=5"],
        api_env(server),
      )

      assert_equal 1, code
      assert_empty output
      assert_match "unknown record", error
      assert_equal 1, server.calls.size
      assert_equal "POST", server.calls.last.method
      assert_equal "/api/fulfillment_requests", server.calls.last.path
      assert_equal 1, server.fulfillment_request_records.size
    end
  end

  def test_create_of_a_missing_request_hints_at_the_manage_requests_scope
    with_server do |server|
      server.path_failures["/api/fulfillment_requests"] = {
        HTTP::Status::NOT_FOUND,
        %({"success":false,"error":{"code":"not_found","message":"Not Found"}}),
      }

      code, output, error = run_cli(
        ["fulfillment-requests", "create", "--request-id=1", "--reserved=5"],
        api_env(server),
      )

      assert_equal 1, code
      assert_empty output
      assert_includes error, "Not Found"
      assert_includes error, "manage:requests"
      assert_includes error, "drarctl auth login"
      refute_includes error, server.access_token
      assert_equal "POST", server.calls.last.method
      assert_equal "/api/fulfillment_requests", server.calls.last.path
    end
  end

  def test_create_of_a_non_404_api_error_does_not_hint_at_the_manage_requests_scope
    [HTTP::Status::UNPROCESSABLE_ENTITY, HTTP::Status::INTERNAL_SERVER_ERROR].each do |status|
      with_server do |server|
        server.path_failures["/api/fulfillment_requests"] = {
          status,
          %({"success":false,"error":{"code":"failure","message":"the API refused the request"}}),
        }

        code, output, error = run_cli(
          ["fulfillment-requests", "create", "--request-id=1", "--reserved=5"],
          api_env(server),
        )

        assert_equal 1, code, status.to_s
        assert_empty output, status.to_s
        assert_includes error, "the API refused the request", status.to_s
        refute_includes error, "manage:requests", status.to_s
        refute_includes error, "drarctl auth login", status.to_s
      end
    end
  end

  def test_create_accepts_a_request_id_larger_than_int32
    with_server do |server|
      server.request_records << JSON.parse(
        %({"id": 2147483648, "type": "print", "state": "confirmed", "quantity": 1, "product": {"name_uk": "Tourniquet"}, "created_at": "2026-11-30T10:00:00Z"}),
      )

      code, output, error = run_cli(
        ["fulfillment-requests", "create", "--request-id=2147483648", "--reserved=5"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      post = server.calls.find { |call| call.method == "POST" && call.path == "/api/fulfillment_requests" }
      refute_nil post
      body = JSON.parse(post.not_nil!.body.not_nil!)
      assert_equal 2147483648_i64, body["request_id"].as_i64
      assert_equal 2147483648_i64, server.fulfillment_request_records.last["request_id"].as_i64
      assert_includes output, "request     2147483648"
    end
  end

  def test_create_help_names_the_summary_and_all_flags
    code, output, error = run_cli(["fulfillment-requests", "create", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "Usage: drarctl fulfillment-requests create [flags]"
    assert_match /create a fulfillment request/i, output
    [
      "--request-id=ID",
      "--reserved=N",
      "--time-to-print=N",
      "--printer-id=ID",
    ].each do |flag|
      assert_includes output, flag
    end
    assert_includes output, "Printer id used for the test object (positive integer)"
    refute_includes output, "--request="
    refute_includes output, "--printer="
    refute_includes output, "--reserved-quantity"

    examples = output.lines.select { |line| line.starts_with?("  $ drarctl fulfillment-requests create ") }
    refute_empty examples, "expected an example for fulfillment-requests create:\n#{output}"
    assert examples.any?(&.includes?("--request-id=1")), "expected an example with --request-id=1:\n#{output}"
    assert examples.any?(&.includes?("--printer-id=7")), "expected an example with --printer-id=7:\n#{output}"
    assert examples.none?(&.includes?("--request=")), "expected no example with --request=:\n#{output}"
    assert examples.none?(&.includes?("--printer=")), "expected no example with --printer=:\n#{output}"
  end

  def test_the_resource_help_lists_create
    code, output, error = run_cli(["fulfillment-requests", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "create:"
    assert_match /create a fulfillment request/i, output
  end

  def test_the_program_help_and_resource_summary_mention_create_and_update
    code, output, error = run_cli(["--help"], no_env)

    assert_equal 0, code
    assert_empty error
    summary_line = output.lines.find(&.includes?("fulfillment-requests:"))
    assert summary_line, "the program help does not list fulfillment-requests"
    assert_match /create/i, summary_line.not_nil!
    assert_match /update/i, summary_line.not_nil!

    code, output, error = run_cli(["fulfillment-requests", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    first_line = output.lines.find { |line| !line.strip.empty? }
    assert first_line, "the resource help has no summary line"
    assert_match /create/i, first_line.not_nil!
    assert_match /update/i, first_line.not_nil!
  end

  def test_cancel_help_names_the_argument_summary_and_archived_flag
    code, output, error = run_cli(["fulfillment-requests", "cancel", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "Usage: drarctl fulfillment-requests cancel <id> [flags]"
    assert_includes output, "Cancel a fulfillment request"
    assert_includes output, "--archived"
  end

  def test_the_resource_help_lists_cancel
    code, output, error = run_cli(["fulfillment-requests", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "cancel:"
    assert_includes output, "Cancel a fulfillment request"
  end

  def test_the_program_help_and_resource_summary_mention_cancel
    code, output, error = run_cli(["--help"], no_env)

    assert_equal 0, code
    assert_empty error
    summary_line = output.lines.find(&.includes?("fulfillment-requests:"))
    assert summary_line, "the program help does not list fulfillment-requests"
    assert_match /cancel/i, summary_line.not_nil!

    code, output, error = run_cli(["fulfillment-requests", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    first_line = output.lines.find { |line| !line.strip.empty? }
    assert first_line, "the resource help has no summary line"
    assert_match /cancel/i, first_line.not_nil!
  end

  def test_cancel_needs_one_argument
    assert_cancel_usage(
      ["fulfillment-requests", "cancel"],
      "fulfillment-requests cancel needs one argument",
    )
  end

  def test_cancel_takes_one_argument
    assert_cancel_usage(
      ["fulfillment-requests", "cancel", "10", "11"],
      "fulfillment-requests cancel takes one argument",
    )
  end

  def test_cancel_refuses_an_id_that_is_not_a_positive_number_before_the_api_call
    ["0", "-1", "abc", "1.5"].each do |id|
      with_server do |server|
        code, output, error = run_cli(
          ["fulfillment-requests", "cancel", "--", id],
          api_env(server),
        )

        assert_equal 2, code
        assert_empty output
        assert_equal "drarctl: fulfillment-requests cancel id needs a positive number\n", error
        assert_empty server.calls
      end
    end
  end

  def test_cancel_rejects_invalid_boolean_values_before_the_api_call
    ["maybe", "yes", "1"].each do |value|
      assert_cancel_usage(
        ["fulfillment-requests", "cancel", "10", "--archived=#{value}"],
        "--archived must be true or false",
      )
    end
  end

  def test_cancel_sends_the_archived_flag_as_the_json_body
    [
      {[] of String, "{}", false},
      {["--archived"], %({"archived":true}), true},
      {["--archived=true"], %({"archived":true}), true},
      {["--archived=false"], %({"archived":false}), false},
    ].each do |flags, expected_body, archived|
      with_server do |server|
        server.fulfillment_report_records.clear
        seed_cancelable_fulfillment_request(server)
        code, _output, error = run_cli(
          ["fulfillment-requests", "cancel", "10"] + flags,
          api_env(server),
        )

        assert_equal 0, code, flags.join(" ")
        assert_empty error, flags.join(" ")
        assert_equal 1, server.calls.size, flags.join(" ")
        call = server.calls.last
        assert_equal "POST", call.method, flags.join(" ")
        assert_equal "/api/fulfillment_requests/10/cancel", call.path, flags.join(" ")
        assert_equal "Bearer #{server.access_token}", call.headers["Authorization"]?, flags.join(" ")
        assert_equal expected_body, call.body.not_nil!, flags.join(" ")
        assert_equal archived, server.fulfillment_request_records.first["archived"].as_bool, flags.join(" ")
      end
    end
  end

  def test_cancel_writes_the_curated_record_in_text
    with_server do |server|
      seed_cancelable_fulfillment_request(server)
      code, output, error = run_cli(["fulfillment-requests", "cancel", "10"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "POST", server.calls.first.method
      assert_equal "/api/fulfillment_requests/10/cancel", server.calls.first.path
      report_call = server.calls.find { |call| call.path == "/api/fulfillment_reports" }
      refute_nil report_call
      assert_equal "10", URI::Params.parse(report_call.not_nil!.query || "")["fulfillment_request_id"]
      flat_lines = output.lines.first(11)
      labels = flat_lines.map(&.split(/\s+/, 2).first)
      assert_equal %w[id state request product variant options reserved printed shipped created_at updated_at], labels
      refute_includes labels, "archived"
      fields = {} of String => String
      flat_lines.each do |line|
        label, value = line.chomp.split(/\s+/, 2)
        fields[label] = value.strip
      end
      assert_equal "Тип: Стандарт", fields["options"]
      assert_equal "cancelled", fields["state"]
      assert_equal "1", fields["reserved"]
      assert_equal "1", fields["printed"]
      assert_equal "1", fields["shipped"]
      assert_equal "fulfillment_reports", output.lines[11].chomp
      body = section(output, "fulfillment_reports")
      refute_nil body
      assert body.not_nil!.any?(&.includes?("20450000000000")), "missing related report:\n#{output}"
      refute_includes output, "archived"

      get_code, get_output, get_error = run_cli(
        ["fulfillment-requests", "get", "10"],
        api_env(server),
      )
      assert_equal 0, get_code
      assert_empty get_error
      assert_equal get_output, output
    end
  end

  def test_cancel_in_json_is_one_curated_object
    with_server do |server|
      seed_cancelable_fulfillment_request(server)
      code, output, error = run_cli(
        ["fulfillment-requests", "cancel", "10", "--format=json"],
        api_env(server),
      )
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert_equal %w[id state request product variant options reserved printed shipped created_at updated_at fulfillment_reports], parsed.as_h.keys
      refute parsed.as_h.has_key?("archived")
      assert_equal "10", parsed["id"].as_s
      assert_equal "cancelled", parsed["state"].as_s
      assert_equal "1", parsed["request"].as_s
      assert_equal "Tourniquet", parsed["product"].as_s
      assert_equal "MEGA (Тип: Стандарт)", parsed["variant"].as_s
      assert_equal "Тип: Стандарт", parsed["options"].as_s
      assert_equal "1", parsed["reserved"].as_s
      assert_equal "1", parsed["printed"].as_s
      assert_equal "1", parsed["shipped"].as_s
      assert_equal "2026-11-30T10:00:00Z", parsed["created_at"].as_s
      assert_equal server.fulfillment_request_records.first["updated_at"].as_s, parsed["updated_at"].as_s
      refute_equal "2026-11-30T10:00:00Z", parsed["updated_at"].as_s
      assert_equal 20, JSON.parse(parsed["fulfillment_reports"].as_a.first.as_s)["id"].as_i

      get_code, get_output, get_error = run_cli(
        ["fulfillment-requests", "get", "10", "--format=json"],
        api_env(server),
      )
      assert_equal 0, get_code
      assert_empty get_error
      assert_equal get_output, output
    end
  end

  def test_cancel_in_json_omits_the_variant_when_the_request_has_none
    with_server do |server|
      server.fulfillment_report_records.clear
      server.fulfillment_request_records.clear
      server.fulfillment_request_records << JSON.parse(%({"id": 10, "state": "application", "request": {"id": 1, "product": {"name": "Patch"}}, "reserved": 5, "printed": 3, "shipped": 0, "created_at": "2026-11-30T10:00:00Z", "updated_at": "2026-11-30T10:00:00Z"}))
      code, output, error = run_cli(
        ["fulfillment-requests", "cancel", "10", "--format=json"],
        api_env(server),
      )
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert_equal %w[id state request product reserved printed shipped created_at updated_at], parsed.as_h.keys
      refute parsed.as_h.has_key?("variant")
      refute parsed.as_h.has_key?("archived")
      assert_equal "cancelled", parsed["state"].as_s
      assert_equal "Patch", parsed["product"].as_s
      assert_equal "0", parsed["reserved"].as_s
      assert_equal "0", parsed["printed"].as_s
      assert_equal "0", parsed["shipped"].as_s
    end
  end

  def test_cancel_in_markdown_is_a_table_of_curated_fields
    with_server do |server|
      seed_cancelable_fulfillment_request(server)
      code, output, error = run_cli(
        ["fulfillment-requests", "cancel", "10", "--format=markdown"],
        api_env(server),
      )
      lines = output.chomp.split("\n")

      assert_equal 0, code
      assert_empty error
      header_cells = lines[0].split("|").map(&.strip).reject(&.empty?)
      assert_equal %w[id state request product variant options reserved printed shipped created_at updated_at fulfillment_reports], header_cells
      refute_includes lines[0], "archived"
      assert lines[1].starts_with?("| ---")
      row_cells = lines[2].split("|").map(&.strip).reject(&.empty?)
      assert_equal 12, row_cells.size
      assert_equal %w[10 cancelled 1 Tourniquet], row_cells[0, 4]
      assert_equal "MEGA (Тип: Стандарт)", row_cells[4]
      assert_equal "Тип: Стандарт", row_cells[5]
      assert_equal %w[1 1 1 2026-11-30T10:00:00Z], row_cells[6, 4]
      assert_equal server.fulfillment_request_records.first["updated_at"].as_s, row_cells[10]
      refute_includes row_cells[11], "{"
      assert_includes row_cells[11], "20"
      assert_includes output, "## fulfillment_reports"
      assert_includes output, "20450000000000"

      get_code, get_output, get_error = run_cli(
        ["fulfillment-requests", "get", "10", "--format=markdown"],
        api_env(server),
      )
      assert_equal 0, get_code
      assert_empty get_error
      assert_equal get_output, output
    end
  end

  def test_cancel_preserves_and_displays_quality_check_passed_from_the_stored_record
    cases = [
      {format: "text", value: "true", expected: "  passed"},
      {format: "text", value: "false", expected: "  not passed"},
      {format: "json", value: "true", expected: "true"},
      {format: "json", value: "false", expected: "false"},
      {format: "markdown", value: "true", expected: "true"},
      {format: "markdown", value: "false", expected: "false"},
    ]

    cases.each_with_index do |entry, index|
      with_server do |server|
        id = 1210 + index
        seed_fulfillment_request_with_request(
          server,
          id,
          %({"id": 1, "product": {"name_uk": "Patch"}}),
          %("quality_check_passed": #{entry[:value]}),
          state: "accepted",
        )

        args = ["fulfillment-requests", "cancel", "#{id}"]
        args << "--format=#{entry[:format]}" unless entry[:format] == "text"
        code, output, error = run_cli(args, api_env(server))

        assert_equal 0, code, entry[:format]
        assert_empty error, entry[:format]
        assert_equal entry[:value] == "true", server.fulfillment_request_records.first["quality_check_passed"].as_bool, entry[:format]
        case entry[:format]
        when "text"
          assert_equal [entry[:expected]], section(output, "quality_check"), entry[:format]
          refute_includes output, "quality_check_passed", entry[:format]
        when "json"
          parsed = JSON.parse(output)
          assert_equal entry[:expected], parsed["quality_check_passed"].as_s, entry[:format]
          assert_equal "cancelled", parsed["state"].as_s, entry[:format]
        when "markdown"
          lines = output.chomp.split("\n")
          headings = lines[0].split('|')[1...-1].map(&.strip)
          cells = lines[2].split('|')[1...-1].map(&.strip)
          assert_equal entry[:expected], cells[headings.index("quality_check_passed").not_nil!], entry[:format]
        end
      end
    end
  end

  def test_cancel_without_credentials_exits_four
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-requests", "cancel", "10"],
        signed_out_env(server),
      )

      assert_equal 4, code
      assert_empty output
      assert_match "not signed in", error
    end
  end

  def test_cancel_with_a_refused_token_exits_four
    with_server do |server|
      seed_cancelable_fulfillment_request(server)
      code, output, error = run_cli(
        ["fulfillment-requests", "cancel", "10"],
        api_env(server, "not-the-token"),
      )

      assert_equal 4, code
      assert_empty output
      assert_match "refused the credentials", error
      assert_includes error, server.api_url
    end
  end

  def test_cancel_of_an_unknown_fulfillment_request_is_a_failure
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-requests", "cancel", "999"],
        api_env(server),
      )

      assert_equal 1, code
      assert_empty output
      assert_match "unknown record", error
      assert_equal 1, server.calls.size
      call = server.calls.last
      assert_equal "POST", call.method
      assert_equal "/api/fulfillment_requests/999/cancel", call.path
    end
  end

  def test_cancel_404_explains_the_missing_record_and_the_write_scope
    with_server do |server|
      server.path_failures["/api/fulfillment_requests/10/cancel"] = {
        HTTP::Status::NOT_FOUND,
        %({"success":false,"error":{"code":"not_found","message":"Not Found"}}),
      }

      code, output, error = run_cli(["fulfillment-requests", "cancel", "10"], api_env(server))

      assert_equal 1, code
      assert_empty output
      assert_includes error, "Not Found"
      assert_includes error, "manage:requests"
      assert_includes error, "drarctl auth login"
      refute_includes error, server.access_token
    end
  end

  def test_cancel_non_404_api_error_does_not_hint_at_the_manage_requests_scope
    with_server do |server|
      server.path_failures["/api/fulfillment_requests/10/cancel"] = {
        HTTP::Status::INTERNAL_SERVER_ERROR,
        %({"success":false,"error":{"code":"failure","message":"the API refused the request"}}),
      }

      code, output, error = run_cli(["fulfillment-requests", "cancel", "10"], api_env(server))

      assert_equal 1, code
      assert_empty output
      assert_includes error, "the API refused the request"
      refute_includes error, "manage:requests"
      refute_includes error, "drarctl auth login"
    end
  end

  def test_cancel_of_a_non_cancelable_fulfillment_request_is_a_failure
    ["cancelled", "fulfilled"].each do |state|
      with_server do |server|
        seed_cancelable_fulfillment_request(server, state)
        before = server.fulfillment_request_records.first.to_json
        code, output, error = run_cli(
          ["fulfillment-requests", "cancel", "10"],
          api_env(server),
        )

        assert_equal 1, code, state
        assert_empty output, state
        assert_match "unknown record", error
        assert_equal 1, server.calls.size, state
        assert_equal "POST", server.calls.last.method, state
        assert_equal "/api/fulfillment_requests/10/cancel", server.calls.last.path, state
        assert_equal before, server.fulfillment_request_records.first.to_json, state
      end
    end
  end

  private def with_active_fulfillment_request(&)
    with_server do |server|
      server.fulfillment_request_records.clear
      server.fulfillment_request_records << JSON.parse(
        %({"id": 10, "state": "accepted", "request": {"id": 1, "internal": "nested-secret", "product": {"name_uk": "Tourniquet"}, "product_variant": {"sku": "MEGA", "slug": "Standard", "options": [{"variant": "Type", "variant_uk": "Тип", "variant_en": "Type", "value": "Standard", "value_uk": "Стандарт", "value_en": "Standard"}]}}, "archived": false, "unrelated": "top-level-secret", "reserved": 4, "printed": 2, "shipped": 1, "created_at": "2026-11-30T10:00:00Z", "updated_at": "2026-11-30T10:00:00Z"}),
      )

      yield server
    end
  end

  def test_archive_is_registered_with_one_argument_and_usage
    command = Drar::CLI::COMMANDS.find do |candidate|
      candidate.resource == "fulfillment-requests" && candidate.action == "archive"
    end

    refute_nil command
    assert command.not_nil!.arity.one?
    assert_equal "<id>", command.not_nil!.usage_arguments
  end

  def test_archive_sends_one_put_with_archived_true_and_prints_the_curated_record
    with_active_fulfillment_request do |server|
      code, output, error = run_cli(
        ["fulfillment-requests", "archive", "10"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal "PUT", server.calls.first.method
      call = server.calls.first
      assert_equal "/api/fulfillment_requests/10", call.path
      assert_equal "Bearer fake-access-token", call.headers["Authorization"]?
      assert_equal %({"archived":true}), call.body
      report_call = server.calls.find { |candidate| candidate.path == "/api/fulfillment_reports" }
      refute_nil report_call
      assert_equal "10", URI::Params.parse(report_call.not_nil!.query || "")["fulfillment_request_id"]
      assert_equal 2, server.calls.size

      lines = output.lines
      assert_equal(
        %w[id state request product variant options reserved printed shipped created_at updated_at],
        lines.first(11).map(&.split(/\s+/, 2).first),
      )
      assert_equal "id          10", lines[0]
      assert_equal "state       cancelled", lines[1]
      assert_equal "request     1", lines[2]
      assert_equal "product     Tourniquet", lines[3]
      assert_equal "variant     MEGA (Тип: Стандарт)", lines[4]
      assert_equal "options     Тип: Стандарт", lines[5]
      assert_equal "reserved    1", lines[6]
      assert_equal "printed     1", lines[7]
      assert_equal "shipped     1", lines[8]
      assert_equal "created_at  2026-11-30T10:00:00Z", lines[9]
      assert lines[10].starts_with?("updated_at  ")
      assert_equal "fulfillment_reports", lines[11].chomp
      body = section(output, "fulfillment_reports")
      refute_nil body
      assert body.not_nil!.any?(&.includes?("20450000000000")), "missing related report:\n#{output}"
      refute_includes output, "nested-secret"
      refute_includes output, "top-level-secret"
      refute_includes output, "archived"

      get_code, get_output, get_error = run_cli(
        ["fulfillment-requests", "get", "10"],
        api_env(server),
      )
      assert_equal 0, get_code
      assert_empty get_error
      assert_equal get_output, output
    end
  end

  def test_archive_in_json_is_one_curated_object
    with_active_fulfillment_request do |server|
      code, output, error = run_cli(
        ["fulfillment-requests", "archive", "10", "--format=json"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal 2, server.calls.size
      parsed = JSON.parse(output)
      assert_equal(
        %w[id state request product variant options reserved printed shipped created_at updated_at fulfillment_reports],
        parsed.as_h.keys,
      )
      assert_equal "10", parsed["id"].as_s
      assert_equal "cancelled", parsed["state"].as_s
      assert_equal "1", parsed["request"].as_s
      assert_equal "Tourniquet", parsed["product"].as_s
      assert_equal "MEGA (Тип: Стандарт)", parsed["variant"].as_s
      assert_equal "Тип: Стандарт", parsed["options"].as_s
      assert_equal "1", parsed["reserved"].as_s
      assert_equal "1", parsed["printed"].as_s
      assert_equal "1", parsed["shipped"].as_s
      assert_equal "2026-11-30T10:00:00Z", parsed["created_at"].as_s
      Time.parse_rfc3339(parsed["updated_at"].as_s)
      assert_equal 20, JSON.parse(parsed["fulfillment_reports"].as_a.first.as_s)["id"].as_i
      refute_includes output, "nested-secret"
      refute_includes output, "top-level-secret"
      refute_includes output, "product_variant"

      get_code, get_output, get_error = run_cli(
        ["fulfillment-requests", "get", "10", "--format=json"],
        api_env(server),
      )
      assert_equal 0, get_code
      assert_empty get_error
      assert_equal get_output, output
    end
  end

  def test_archive_in_markdown_is_a_curated_table
    with_active_fulfillment_request do |server|
      code, output, error = run_cli(
        ["fulfillment-requests", "archive", "10", "--format=markdown"],
        api_env(server),
      )
      lines = output.chomp.split("\n")

      assert_equal 0, code
      assert_empty error
      assert_equal 2, server.calls.size
      assert_includes lines[0], "| id "
      assert_includes lines[0], "| state "
      assert_includes lines[0], "| variant "
      assert_includes lines[0], "| options "
      assert_includes lines[0], "| fulfillment_reports "
      refute_includes lines[0], "archived"
      assert_includes lines[2], "| 10  | cancelled |"
      assert_includes lines[2], "| Tourniquet | MEGA (Тип: Стандарт) |"
      assert_includes lines[2], "| Тип: Стандарт |"
      assert_includes lines[2], "|        1 |       1 |       1 |"
      assert_includes output, "## fulfillment_reports"
      assert_includes output, "20450000000000"
      refute_includes output, %({"id":)
      refute_includes output, "nested-secret"

      get_code, get_output, get_error = run_cli(
        ["fulfillment-requests", "get", "10", "--format=markdown"],
        api_env(server),
      )
      assert_equal 0, get_code
      assert_empty get_error
      assert_equal get_output, output
    end
  end

  def test_archive_preserves_and_displays_quality_check_passed_from_the_stored_record
    cases = [
      {format: "text", value: "true", expected: "  passed"},
      {format: "text", value: "false", expected: "  not passed"},
      {format: "json", value: "true", expected: "true"},
      {format: "json", value: "false", expected: "false"},
      {format: "markdown", value: "true", expected: "true"},
      {format: "markdown", value: "false", expected: "false"},
    ]

    cases.each_with_index do |entry, index|
      with_server do |server|
        id = 1220 + index
        seed_fulfillment_request_with_request(
          server,
          id,
          %({"id": 1, "product": {"name_uk": "Patch"}}),
          %("quality_check_passed": #{entry[:value]}),
          state: "accepted",
        )

        args = ["fulfillment-requests", "archive", "#{id}"]
        args << "--format=#{entry[:format]}" unless entry[:format] == "text"
        code, output, error = run_cli(args, api_env(server))

        assert_equal 0, code, entry[:format]
        assert_empty error, entry[:format]
        assert_equal entry[:value] == "true", server.fulfillment_request_records.first["quality_check_passed"].as_bool, entry[:format]
        case entry[:format]
        when "text"
          assert_equal [entry[:expected]], section(output, "quality_check"), entry[:format]
          refute_includes output, "quality_check_passed", entry[:format]
        when "json"
          parsed = JSON.parse(output)
          assert_equal entry[:expected], parsed["quality_check_passed"].as_s, entry[:format]
          assert_equal "cancelled", parsed["state"].as_s, entry[:format]
        when "markdown"
          lines = output.chomp.split("\n")
          headings = lines[0].split('|')[1...-1].map(&.strip)
          cells = lines[2].split('|')[1...-1].map(&.strip)
          assert_equal entry[:expected], cells[headings.index("quality_check_passed").not_nil!], entry[:format]
        end
      end
    end
  end

  def test_archive_needs_one_argument_before_the_api_call
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-requests", "archive"],
        api_env(server),
      )

      assert_equal 2, code
      assert_empty output
      assert_includes error, "fulfillment-requests archive needs one argument"
      assert_empty server.calls
    end
  end

  def test_archive_takes_one_argument
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-requests", "archive", "10", "11"],
        api_env(server),
      )

      assert_equal 2, code
      assert_empty output
      assert_includes error, "fulfillment-requests archive takes one argument"
      assert_empty server.calls
    end
  end

  def test_archive_refuses_an_id_that_is_not_a_positive_number_before_the_api_call
    ["0", "-1", "abc", "1.5"].each do |id|
      with_server do |server|
        code, output, error = run_cli(
          ["fulfillment-requests", "archive", "--", id],
          api_env(server),
        )

        assert_equal 2, code
        assert_empty output
        assert_equal "drarctl: fulfillment-requests archive id needs a positive number\n", error
        assert_empty server.calls
      end
    end
  end

  def test_archive_without_credentials_exits_four_without_an_api_call
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-requests", "archive", "10"],
        signed_out_env(server),
      )

      assert_equal 4, code
      assert_empty output
      assert_match "not signed in", error
      assert_empty server.calls
    end
  end

  def test_archive_with_a_refused_token_exits_four
    with_active_fulfillment_request do |server|
      code, output, error = run_cli(
        ["fulfillment-requests", "archive", "10"],
        api_env(server, "not-the-token"),
      )

      assert_equal 4, code
      assert_empty output
      assert_match "refused the credentials", error
      assert_includes error, server.api_url
    end
  end

  def test_archive_of_an_unknown_fulfillment_request_is_a_failure
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-requests", "archive", "999"],
        api_env(server),
      )

      assert_equal 1, code
      assert_empty output
      assert_match "unknown record", error
      assert_equal 1, server.calls.size
      assert_equal "PUT", server.calls.last.method
      assert_equal "/api/fulfillment_requests/999", server.calls.last.path
    end
  end

  def test_archive_404_explains_the_missing_record_and_the_write_scope
    with_server do |server|
      server.path_failures["/api/fulfillment_requests/10"] = {
        HTTP::Status::NOT_FOUND,
        %({"success":false,"error":{"code":"not_found","message":"Not Found"}}),
      }

      code, output, error = run_cli(["fulfillment-requests", "archive", "10"], api_env(server))

      assert_equal 1, code
      assert_empty output
      assert_includes error, "Not Found"
      assert_includes error, "manage:requests"
      assert_includes error, "drarctl auth login"
      refute_includes error, server.access_token
    end
  end

  def test_archive_non_404_api_error_does_not_hint_at_the_manage_requests_scope
    with_server do |server|
      server.path_failures["/api/fulfillment_requests/10"] = {
        HTTP::Status::INTERNAL_SERVER_ERROR,
        %({"success":false,"error":{"code":"failure","message":"the API refused the request"}}),
      }

      code, output, error = run_cli(["fulfillment-requests", "archive", "10"], api_env(server))

      assert_equal 1, code
      assert_empty output
      assert_includes error, "the API refused the request"
      refute_includes error, "manage:requests"
      refute_includes error, "drarctl auth login"
    end
  end

  def test_archive_help_names_the_summary_and_the_global_flags_without_own_flags
    code, output, error = run_cli(["fulfillment-requests", "archive", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "Usage: drarctl fulfillment-requests archive <id> [flags]"
    assert_includes output, "Archive a fulfillment request"
    assert_includes output, "GLOBAL OPTIONS"
    assert_includes output, "--format=FORMAT"
    assert_includes output, "--verbose"
    refute_includes output, "FULFILLMENT-REQUESTS ARCHIVE OPTIONS"
    refute_includes output, "--archived"
  end

  def test_the_resource_help_lists_archive
    code, output, error = run_cli(["fulfillment-requests", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "archive:"
    assert_includes output, "Archive a fulfillment request"
  end

  def test_the_program_help_and_resource_summary_mention_archive
    code, output, error = run_cli(["--help"], no_env)

    assert_equal 0, code
    assert_empty error
    summary_line = output.lines.find(&.includes?("fulfillment-requests:"))
    assert summary_line, "the program help does not list fulfillment-requests"
    assert_match /archive/i, summary_line.not_nil!

    code, output, error = run_cli(["fulfillment-requests", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    first_line = output.lines.find { |line| !line.strip.empty? }
    assert first_line, "the resource help has no summary line"
    assert_match /archive/i, first_line.not_nil!
  end

  def test_archive_rejects_command_specific_flags_before_the_api_call
    command = Drar::CLI::COMMANDS.find do |candidate|
      candidate.resource == "fulfillment-requests" && candidate.action == "archive"
    end
    refute_nil command, "fulfillment-requests archive should be registered"

    [["--archived=false"], ["--reserved=6"]].each do |flags|
      with_server do |server|
        code, output, error = run_cli(
          ["fulfillment-requests", "archive", "10"] + flags,
          api_env(server),
        )

        assert_equal 2, code, flags.join(" ")
        assert_empty output, flags.join(" ")
        assert_equal "drarctl: unknown flag #{flags.first}\n", error, flags.join(" ")
        assert_empty server.calls, flags.join(" ")
      end
    end
  end

  alias MultipartPart = NamedTuple(headers: Hash(String, String), body: String)

  private def with_temp_file(name : String, content : String = "image-bytes", &)
    directory = File.join(Dir.tempdir, "drarctl-cli-attach-test-#{Process.pid}-#{Random::Secure.hex(8)}")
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
    directory = File.join(Dir.tempdir, "drarctl-cli-attach-test-#{Process.pid}-#{Random::Secure.hex(8)}")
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
    directory = File.join(Dir.tempdir, "drarctl-cli-attach-dir-#{Process.pid}-#{Random::Secure.hex(8)}")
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

  private def seed_attachment(server : Drar::Fake::Server, id : Int32) : Nil
    record = JSON.parse({
      "id"           => id,
      "filename"     => "photo.jpg",
      "content_type" => "image/jpeg",
      "byte_size"    => 11,
      "url"          => "https://files.example.test/attachments/#{id}/photo.jpg",
      "created_at"   => "2026-12-01T10:00:00Z",
    }.to_json)
    server.attachment_records << record
    server.fulfillment_request_records.first.as_h["quality_checks"] = JSON.parse("[#{record.to_json}]")
  end

  def test_upload_and_remove_are_registered_under_fulfillment_requests
    commands = Drar::CLI::COMMANDS.select { |command| command.resource == "fulfillment-requests" }
    upload = commands.find { |command| command.action == "upload" }
    remove = commands.find { |command| command.action == "remove" }

    refute_nil upload
    assert_equal "Upload a quality check file to a fulfillment request", upload.not_nil!.summary
    refute_nil remove
    assert_equal "Remove an uploaded quality check attachment from a fulfillment request", remove.not_nil!.summary
    refute commands.any? { |command| command.action == "attach-image" }
    refute commands.any? { |command| command.action == "remove-image" }
  end

  def test_upload_help_names_the_argument_summary_file_flag_and_example
    code, output, error = run_cli(["fulfillment-requests", "upload", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "Usage: drarctl fulfillment-requests upload <id> [flags]"
    assert_includes output, "Upload a quality check file to a fulfillment request"
    assert_includes output, "--file"
    assert_includes output, "drarctl fulfillment-requests upload 10 --file=photo.jpg"
  end

  def test_remove_help_names_the_argument_summary_and_has_no_file_flag
    code, output, error = run_cli(["fulfillment-requests", "remove", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "Usage: drarctl fulfillment-requests remove <attachment-id> [flags]"
    assert_includes output, "Remove an uploaded quality check attachment from a fulfillment request"
    refute_includes output, "--file"
  end

  def test_the_resource_help_lists_upload_and_remove
    code, output, error = run_cli(["fulfillment-requests", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "upload:"
    assert_includes output, "Upload a quality check file to a fulfillment request"
    assert_includes output, "remove:"
    assert_includes output, "Remove an uploaded quality check attachment from a fulfillment request"
    refute_includes output, "attach-image:"
    refute_includes output, "remove-image:"
  end

  def test_upload_needs_one_argument_and_takes_one_argument
    code, output, error = run_cli(["fulfillment-requests", "upload"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match "fulfillment-requests upload needs one argument", error

    code, output, error = run_cli(
      ["fulfillment-requests", "upload", "10", "11", "--file=photo.jpg"],
      no_env,
    )

    assert_equal 2, code
    assert_empty output
    assert_match "fulfillment-requests upload takes one argument", error
  end

  def test_upload_refuses_an_id_that_is_not_a_positive_number_before_the_api_call
    with_server do |server|
      with_temp_file("photo.jpg") do |path|
        ["0", "-1", "abc", "1.5"].each do |id|
          code, output, error = run_cli(
            ["fulfillment-requests", "upload", "--file=#{path}", "--", id],
            signed_out_env(server),
          )

          assert_equal 2, code, id
          assert_empty output, id
          assert_equal "drarctl: fulfillment-requests upload id needs a positive number\n", error, id
          assert_empty server.calls, id
        end
      end
    end
  end

  def test_upload_needs_file_before_the_api_call
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-requests", "upload", "10"],
        signed_out_env(server),
      )

      assert_equal 2, code
      assert_empty output
      assert_equal "drarctl: fulfillment-requests upload needs --file\n", error
      assert_empty server.calls

      code, output, error = run_cli(
        ["fulfillment-requests", "upload", "10", "--file="],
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
      missing = File.join(Dir.tempdir, "drarctl-missing-#{Process.pid}-#{Random::Secure.hex(8)}.jpg")
      code, output, error = run_cli(
        ["fulfillment-requests", "upload", "10", "--file=#{missing}"],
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
          ["fulfillment-requests", "upload", "10", "--file=#{path}"],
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
          ["fulfillment-requests", "upload", "10", "--file=#{path}"],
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
            ["fulfillment-requests", "upload", "10", "--file=#{path}"],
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

  def test_upload_refuses_a_file_of_100_mb_before_the_api_call
    with_server do |server|
      [100_u64 * 1024_u64 * 1024_u64, 100_u64 * 1024_u64 * 1024_u64 + 1_u64].each do |size|
        with_sparse_file("huge.jpg", size) do |path|
          code, output, error = run_cli(
            ["fulfillment-requests", "upload", "10", "--file=#{path}"],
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

  def test_upload_uploads_a_quality_check_image_and_writes_the_record_in_text
    with_server do |server|
      with_temp_file("photo.jpg", "image-bytes") do |path|
        code, output, error = run_cli(
          ["fulfillment-requests", "upload", "10", "--file=#{path}"],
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
        assert_equal "FulfillmentRequest", fields["record_type"]
        assert_equal "10", fields["record_id"]
        assert_equal "quality_checks", fields["name"]
        file = multipart_file_part(parts)
        assert_includes file[:headers]["content-disposition"].not_nil!, %(filename="photo.jpg")
        assert_equal "image/jpeg", file[:headers]["content-type"]
        assert_equal "image-bytes", file[:body]

        stored = server.attachment_records.last
        assert_equal 1, stored["id"].as_i
        assert_equal "photo.jpg", stored["filename"].as_s
        assert_equal "image/jpeg", stored["content_type"].as_s
        assert_equal 11, stored["byte_size"].as_i
        checks = server.fulfillment_request_records.first["quality_checks"].as_a
        assert_equal 1, checks.size
        assert_equal 1, checks.first["id"].as_i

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
        ["id", "filename", "content_type", "byte_size", "url", "created_at"].each do |key|
          assert_includes keys, key
        end
        assert_equal "1", values["id"]
        assert_equal "photo.jpg", values["filename"]
        assert_equal "image/jpeg", values["content_type"]
        assert_equal "11", values["byte_size"]
        assert_equal stored["url"].as_s, values["url"]
        assert_equal stored["created_at"].as_s, values["created_at"]
      end
    end
  end

  def test_upload_in_json_is_one_object_with_the_attachment_fields
    with_server do |server|
      with_temp_file("photo.jpg", "image-bytes") do |path|
        code, output, error = run_cli(
          ["fulfillment-requests", "upload", "10", "--file=#{path}", "--format=json"],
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
        assert_equal stored["created_at"].as_s, parsed["created_at"].as_s
      end
    end
  end

  def test_upload_in_markdown_is_a_table_of_the_attachment_fields
    with_server do |server|
      with_temp_file("photo.jpg", "image-bytes") do |path|
        code, output, error = run_cli(
          ["fulfillment-requests", "upload", "10", "--file=#{path}", "--format=markdown"],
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
          "id"           => "1",
          "filename"     => "photo.jpg",
          "content_type" => "image/jpeg",
          "byte_size"    => "11",
          "url"          => stored["url"].as_s,
          "created_at"   => stored["created_at"].as_s,
        }.each do |key, value|
          assert_equal value, row[keys.index(key).not_nil!], key
        end
      end
    end
  end

  def test_upload_of_a_video_prints_the_download_url_and_not_an_image_url
    with_server do |server|
      with_temp_file("clip.mp4", "video-bytes") do |path|
        code, output, error = run_cli(
          ["fulfillment-requests", "upload", "10", "--file=#{path}"],
          api_env(server),
        )

        assert_equal 0, code
        assert_empty error
        stored = server.attachment_records.last
        assert_equal "video/mp4", stored["content_type"].as_s
        refute_empty stored["download_url"].as_s
        refute stored.as_h.has_key?("url")
        lines = output.chomp.split("\n")
        labels = lines.map(&.split(/\s+/, 2).first)
        assert_includes labels, "download_url"
        refute_includes labels, "url"
        values = {} of String => String
        lines.each do |line|
          pair = line.split(/\s+/, 2)
          values[pair[0]] = pair[1]? || ""
        end
        assert_equal stored["download_url"].as_s, values["download_url"]
        assert_equal "clip.mp4", values["filename"]
        assert_equal "video/mp4", values["content_type"]
      end
    end
  end

  def test_upload_of_an_unknown_fulfillment_request_is_a_failure
    with_server do |server|
      with_temp_file("photo.jpg") do |path|
        code, output, error = run_cli(
          ["fulfillment-requests", "upload", "999", "--file=#{path}"],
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

  def test_upload_maps_a_quality_checks_server_error_to_the_file_flag
    with_temp_file("photo.jpg", "image-bytes") do |path|
      body = <<-JSON
        {"success":false,"error":{"fields":{"quality_checks":[{"code":"content_type_invalid","message":"is not an accepted file type"}]}}}
        JSON
      with_json_stub(body, HTTP::Status::UNPROCESSABLE_ENTITY) do |url|
        env = {"DRAR_API_URL" => url, "DRAR_ACCESS_TOKEN" => "some-token"}
        code, output, error = run_cli(
          ["fulfillment-requests", "upload", "10", "--file=#{path}"],
          env,
        )

        assert_equal 1, code
        assert_empty output
        assert_equal(
          "drarctl: fulfillment-requests upload: the server rejected these values\n" \
          "* --file=#{path} (quality_checks): is not an accepted file type\n",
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
          ["fulfillment-requests", "upload", "10", "--file=#{path}"],
          env,
        )

        assert_equal 1, code
        assert_empty output
        assert_equal(
          "drarctl: fulfillment-requests upload: the server rejected these values\n" \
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
          ["fulfillment-requests", "upload", "10", "--file=#{path}"],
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
          ["fulfillment-requests", "upload", "10", "--file=#{path}"],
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
    code, output, error = run_cli(["fulfillment-requests", "remove"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match "fulfillment-requests remove needs one argument", error

    code, output, error = run_cli(["fulfillment-requests", "remove", "31", "32"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match "fulfillment-requests remove takes one argument", error
  end

  def test_remove_refuses_an_id_that_is_not_a_positive_number_before_the_api_call
    with_server do |server|
      ["0", "-1", "abc", "1.5"].each do |id|
        code, output, error = run_cli(
          ["fulfillment-requests", "remove", "--", id],
          api_env(server),
        )

        assert_equal 2, code, id
        assert_empty output, id
        assert_equal "drarctl: fulfillment-requests remove id needs a positive number\n", error, id
        assert_empty server.calls, id
      end
    end
  end

  def test_remove_deletes_the_attachment_and_writes_the_id_in_text
    with_server do |server|
      seed_attachment(server, 31)

      code, output, error = run_cli(["fulfillment-requests", "remove", "31"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "id  31\n", output
      assert_equal 1, server.calls.size
      call = server.calls.last
      assert_equal "DELETE", call.method
      assert_equal "/api/attachments/31", call.path
      assert_equal "Bearer #{server.access_token}", call.headers["Authorization"]?
      assert_empty server.attachment_records
      assert_empty server.fulfillment_request_records.first["quality_checks"].as_a
    end
  end

  def test_remove_in_json_is_one_object_with_the_id
    with_server do |server|
      seed_attachment(server, 31)

      code, output, error = run_cli(
        ["fulfillment-requests", "remove", "31", "--format=json"],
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
      seed_attachment(server, 31)

      code, output, error = run_cli(
        ["fulfillment-requests", "remove", "31", "--format=markdown"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal "| id  |\n| --- |\n| 31  |\n", output
    end
  end

  def test_remove_of_an_unknown_attachment_is_a_failure
    with_server do |server|
      code, output, error = run_cli(["fulfillment-requests", "remove", "999"], api_env(server))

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
        ["fulfillment-requests", "remove", "31"],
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
        ["fulfillment-requests", "remove", "31"],
        api_env(server, "not-the-token"),
      )

      assert_equal 4, code
      assert_empty output
      assert_match "refused the credentials", error
      assert_includes error, server.api_url
    end
  end
end
