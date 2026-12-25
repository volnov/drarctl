require "json"
require "minitest/autorun"
require "uri"

require "../../cli"
require "../test_helper"

# :nodoc:
class CLICommandsListArgumentsTest < Minitest::Test
  include Drar::CLI::TestHelper

  PAGINATED_COMMANDS = [
    ["requests", "list"],
    ["fulfillment-requests", "list"],
    ["fulfillment-reports", "list"],
    ["printers", "list"],
  ]

  # Every list command: the API-backed lists and the local catalogs.
  LIST_COMMANDS = [
    ["requests", "list"],
    ["fulfillment-requests", "list"],
    ["fulfillment-reports", "list"],
    ["printers", "list"],
    ["printer-models", "list"],
    ["printer-manufacturers", "list"],
  ]

  # A flag, the query parameter it stands for, and the value it sends.
  REQUEST_FILTERS = [
    {"--query=Tourniquet", "query", "Tourniquet"},
    {"--search=Tourniquet", "query", "Tourniquet"},
    {"--type=print", "type", "print"},
    {"--type=soldering", "type", "soldering"},
    {"--scope=engineering", "scope", "engineering"},
    {"--scope=international", "scope", "international"},
    {"--scope=dummy", "scope", "dummy"},
    {"--scope=medical", "scope", "medical"},
    {"--scope=veteran", "scope", "veteran"},
    {"--scope=special", "scope", "special"},
    {"--sort=created_at", "sort", "created_at"},
    {"--sort=-created_at", "sort", "-created_at"},
    {"--sort=created_at,-id", "sort", "created_at,-id"},
    {"--difficulty=1,2", "difficulty", "1,2"},
    {"--category=3", "category", "3"},
    {"--filament-type=1,2", "filament_type", "1,2"},
    {"--printer-type=0", "printer_type", "0"},
    {"--nozzle-diameter=0.4,0.6", "nozzle_diameter", "0.4,0.6"},
    {"--product-color=black,white", "color", "black,white"},
    {"--region=харківська область", "region", "Харківська область"},
    {"--min-product-size=10", "min_product_size", "10"},
    {"--max-product-size=250", "max_product_size", "250"},
  ]

  REQUEST_BOOLEANS = [
    "special",
    "special-for-user",
    "quality-control",
    "quality-check-passed",
    "post-processing-enabled",
  ]

  # The paginated list commands and the web page each opens.
  WEB_COMMANDS = [
    {["requests", "list"], "/print-tasks"},
    {["requests", "list", "--type=soldering"], "/soldering-tasks"},
    {["fulfillment-requests", "list"], "/my-tasks/active"},
    {["fulfillment-reports", "list"], "/my-tasks/fulfillment-reports"},
    {["printer-models", "list"], "/profile/equipment/printers"},
    {["printer-manufacturers", "list"], "/profile/equipment/printers"},
  ]

  # A command and a flag it declares, passed with an empty value.
  EMPTY_LIST_VALUES = [
    {["requests", "list"], "--query"},
    {["requests", "list"], "--day-start"},
    {["requests", "list"], "--day-finish"},
    {["fulfillment-requests", "list"], "--limit"},
    {["fulfillment-requests", "list"], "--state"},
    {["fulfillment-requests", "list"], "--query"},
    {["fulfillment-requests", "list"], "--search"},
    {["fulfillment-requests", "list"], "--sort"},
    {["fulfillment-requests", "list"], "--day-start"},
    {["fulfillment-requests", "list"], "--day-finish"},
    {["fulfillment-reports", "list"], "--limit"},
    {["fulfillment-reports", "list"], "--fulfillment-request-id"},
    {["fulfillment-reports", "list"], "--day-start"},
    {["fulfillment-reports", "list"], "--day-finish"},
    {["printers", "list"], "--limit"},
  ]

  def no_env : Hash(String, String)
    Hash(String, String).new
  end

  # The parameters of the last API call, decoded.
  private def query(server : Drar::Fake::Server) : Hash(String, String)
    call = server.calls.last?
    return Hash(String, String).new unless call

    URI::Params.parse(call.query || "").to_h
  end

  # The default page of a paginated list, plus *extra* filters.
  private def defaults(extra : Hash(String, String) = Hash(String, String).new) : Hash(String, String)
    {"page" => "1", "per_page" => "30"}.merge(extra)
  end

  # Runs *args* and asserts the API was called once with *expected* parameters.
  private def assert_query(args : Array(String), expected : Hash(String, String)) : Nil
    with_server do |server|
      code, _output, error = run_cli(args, api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal expected, query(server)
    end
  end

  # Runs *args* and asserts a usage error carrying *message*, with no API call.
  private def assert_usage(args : Array(String), message : String) : Nil
    with_server do |server|
      code, output, error = run_cli(args, api_env(server))

      assert_equal 2, code
      assert_empty output
      assert_includes error, message
      assert_empty server.calls
    end
  end

  # Asserts the help line for *flag* ends with exactly *description*.
  private def assert_help(output : String, flag : String, description : String) : Nil
    line = output.lines.find(&.includes?(flag))

    assert line, "the help does not list #{flag}"
    assert_match /#{Regex.escape(flag)}\s+#{Regex.escape(description)}$/, line.not_nil!
  end

  def test_page_flag_is_rejected_as_an_unknown_flag
    LIST_COMMANDS.each do |command|
      ["--page=2", "--page=", "--page"].each do |flag|
        assert_usage(command + [flag], "unknown flag --page")
      end
    end
  end

  def test_limit_sets_the_page_size
    PAGINATED_COMMANDS.each do |command|
      assert_query(command + ["--limit=5"], defaults({"per_page" => "5"}))
    end
  end

  def test_per_page_is_rejected_as_an_unknown_flag
    LIST_COMMANDS.each do |command|
      assert_usage(command + ["--per-page=5"], "unknown flag --per-page")
    end
  end

  def test_per_page_is_rejected_even_alongside_limit
    PAGINATED_COMMANDS.each do |command|
      assert_usage(command + ["--limit=5", "--per-page=5"], "unknown flag --per-page")
    end
  end

  def test_limit_refuses_a_non_positive_or_non_numeric_value
    PAGINATED_COMMANDS.each do |command|
      {"0", "-1", "abc"}.each do |value|
        assert_usage(command + ["--limit=#{value}"], "--limit needs a positive number")
      end
    end
  end

  def test_limit_is_documented_without_page
    [
      {["requests", "list"], "50"},
      {["fulfillment-requests", "list"], "100"},
      {["fulfillment-reports", "list"], "100"},
      {["printers", "list"], "100"},
    ].each do |command, max|
      code, output, error = run_cli(command + ["--help"], no_env)

      assert_equal 0, code
      assert_empty error
      refute_includes output, "--page"

      limit_line = output.lines.find(&.includes?("--limit=N"))
      assert limit_line, "the help does not list --limit=N"
      assert_includes limit_line.not_nil!, "default 30"
      assert_includes limit_line.not_nil!, "max #{max}"
      assert_match /paginate/i, limit_line.not_nil!
      refute_includes output, "--per-page"
    end
  end

  def test_every_list_command_help_omits_page_and_per_page_but_documents_limit
    LIST_COMMANDS.each do |command|
      code, output, error = run_cli(command + ["--help"], no_env)

      assert_equal 0, code
      assert_empty error
      refute_includes output, "--page"
      refute_includes output, "--per-page"
      assert_includes output, "--limit=N"
    end
  end

  def test_requests_passes_each_filter_through
    REQUEST_FILTERS.each do |flag, name, value|
      assert_query(["requests", "list", flag], defaults({name => value}))
    end
  end

  def test_requests_refuses_values_that_are_not_marten_syntax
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
        code, output, error = run_cli(["requests", "list", "--sort=#{value}"], api_env(server))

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

  def test_requests_boolean_filters_take_a_bare_or_explicit_value
    REQUEST_BOOLEANS.each do |name|
      parameter = name.tr("-", "_")

      assert_query(["requests", "list", "--#{name}"], defaults({parameter => "true"}))
      assert_query(["requests", "list", "--#{name}=true"], defaults({parameter => "true"}))
      assert_query(["requests", "list", "--#{name}=false"], defaults({parameter => "false"}))
    end
  end

  def test_requests_refuses_an_unknown_boolean_value
    assert_usage(["requests", "list", "--special=maybe"], "--special must be true or false")
  end

  def test_requests_type_must_be_known
    assert_usage(["requests", "list", "--type=resin"], "--type must be one of print, soldering")
  end

  def test_requests_scope_must_be_known
    with_server do |server|
      code, output, error = run_cli(["requests", "list", "--scope=bogus"], api_env(server))

      assert_equal 2, code
      assert_empty output
      assert_includes error, "--scope"
      ["engineering", "international", "dummy", "medical", "veteran", "special"].each do |allowed|
        assert_includes error, allowed
      end
      assert_empty server.calls
    end
  end

  def test_requests_request_scope_flag_is_no_longer_accepted
    assert_usage(["requests", "list", "--request-scope=medical"], "unknown flag --request-scope")
  end

  def test_requests_owned_request_flag_is_no_longer_accepted
    assert_usage(["requests", "list", "--owned-request=7"], "unknown flag --owned-request")
  end

  def test_requests_query_and_search_are_aliases
    assert_query(
      ["requests", "list", "--query=Tourniquet", "--search=Tourniquet"],
      defaults({"query" => "Tourniquet"}),
    )
    assert_usage(
      ["requests", "list", "--query=Tourniquet", "--search=Patch"],
      "--query and --search are aliases; pass only one",
    )
  end

  def test_requests_numeric_filters_refuse_invalid_values
    {"--min-product-size", "--max-product-size"}.each do |flag|
      {"0", "-1", "abc"}.each do |value|
        assert_usage(["requests", "list", "#{flag}=#{value}"], "#{flag} needs a positive number")
      end
    end
  end

  def test_requests_help_documents_its_filters
    code, output, error = run_cli(["requests", "list", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    [
      "--query=TEXT",
      "--search=TEXT",
      "--type=TYPE",
      "--scope=SCOPE",
      "--difficulty=LIST",
      "--min-product-size=MM",
    ].each { |flag| assert_includes output, flag }
  end

  def test_requests_filters_do_not_change_the_rendering
    with_server do |server|
      plain_code, plain, plain_error = run_cli(["requests", "list"], api_env(server))
      code, filtered, error = run_cli(["requests", "list", "--type=print"], api_env(server))

      assert_equal 0, plain_code
      assert_empty plain_error
      assert_equal 0, code
      assert_empty error
      assert_equal plain, filtered
    end
  end

  def test_requests_day_filters_pass_through
    assert_query(
      ["requests", "list", "--day-start=2025-05-01"],
      defaults({"day_start" => "2025-05-01"}),
    )
    assert_query(
      ["requests", "list", "--day-finish=2025-06-01"],
      defaults({"day_end" => "2025-06-01"}),
    )
  end

  def test_requests_day_filters_send_together
    assert_query(
      ["requests", "list", "--day-start=2025-05-01", "--day-finish=2025-06-01"],
      defaults({"day_start" => "2025-05-01", "day_end" => "2025-06-01"}),
    )
  end

  def test_fulfillment_requests_passes_each_filter_through
    [
      {"--query=Tourniquet", "query", "Tourniquet"},
      {"--search=Tourniquet", "query", "Tourniquet"},
      {"--sort=created_at", "sort", "created_at"},
      {"--sort=-created_at", "sort", "-created_at"},
      {"--sort=created_at,-id", "sort", "created_at,-id"},
      {"--request-id=10", "request_id", "10"},
      {"--product-code=ABC-123", "product_code", "ABC-123"},
      {"--request-type=print", "request_type", "print"},
      {"--request-type=soldering", "request_type", "soldering"},
      {"--archived", "archived", "true"},
      {"--archived=true", "archived", "true"},
      {"--archived=false", "archived", "false"},
    ].each do |flag, name, value|
      assert_query(["fulfillment-requests", "list", flag], defaults({name => value}))
    end
  end

  def test_fulfillment_requests_query_and_search_are_aliases
    assert_query(
      ["fulfillment-requests", "list", "--query=Tourniquet", "--search=Tourniquet"],
      defaults({"query" => "Tourniquet"}),
    )
    assert_usage(
      ["fulfillment-requests", "list", "--query=Tourniquet", "--search=Patch"],
      "--query and --search are aliases; pass only one",
    )
  end

  def test_fulfillment_requests_state_maps_to_archived
    assert_query(["fulfillment-requests", "list", "--state=archived"], defaults({"archived" => "true"}))
    assert_query(["fulfillment-requests", "list", "--state=active"], defaults({"archived" => "false"}))
    assert_query(["fulfillment-requests", "list", "--state=all"], defaults)
  end

  def test_fulfillment_requests_state_and_archived_cannot_be_combined
    assert_usage(
      ["fulfillment-requests", "list", "--state=active", "--archived=false"],
      "--state and --archived are the same filter; pass only one",
    )
  end

  def test_fulfillment_requests_state_must_be_known
    with_server do |server|
      code, output, error = run_cli(["fulfillment-requests", "list", "--state=pending"], api_env(server))

      assert_equal 2, code
      assert_empty output
      assert_includes error, "--state"
      assert_includes error, "archived"
      assert_includes error, "active"
      assert_includes error, "all"
      assert_empty server.calls
    end
  end

  def test_fulfillment_requests_refuses_an_unknown_boolean_value
    assert_usage(
      ["fulfillment-requests", "list", "--archived=maybe"],
      "--archived must be true or false",
    )
  end

  def test_fulfillment_requests_request_type_must_be_known
    with_server do |server|
      code, output, error = run_cli(
        ["fulfillment-requests", "list", "--request-type=resin"],
        api_env(server),
      )

      assert_equal 2, code
      assert_empty output
      assert_includes error, "--request-type"
      assert_includes error, "print"
      assert_includes error, "soldering"
      assert_empty server.calls
    end
  end

  def test_fulfillment_requests_request_id_refuses_invalid_values
    {"0", "-1", "abc"}.each do |value|
      assert_usage(
        ["fulfillment-requests", "list", "--request-id=#{value}"],
        "--request-id needs a positive number",
      )
    end
  end

  def test_fulfillment_requests_help_documents_its_filters
    code, output, error = run_cli(["fulfillment-requests", "list", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    [
      "--archived [=BOOL]",
      "--state=STATE",
      "--query=TEXT",
      "--search=TEXT",
      "--sort=SORT",
      "--request-id=ID",
      "--product-code=CODE",
      "--request-type=TYPE",
    ].each { |flag| assert_includes output, flag }
  end

  def test_fulfillment_requests_filters_do_not_change_the_rendering
    with_server do |server|
      plain_code, plain, plain_error = run_cli(["fulfillment-requests", "list"], api_env(server))
      code, filtered, error = run_cli(["fulfillment-requests", "list", "--state=active"], api_env(server))

      assert_equal 0, plain_code
      assert_empty plain_error
      assert_equal 0, code
      assert_empty error
      assert_equal "false", query(server)["archived"]?
      assert_equal plain, filtered
    end
  end

  def test_fulfillment_requests_day_filters_pass_through
    assert_query(
      ["fulfillment-requests", "list", "--day-start=2025-05-01"],
      defaults({"day_start" => "2025-05-01"}),
    )
    assert_query(
      ["fulfillment-requests", "list", "--day-finish=2025-06-01"],
      defaults({"day_end" => "2025-06-01"}),
    )
  end

  def test_fulfillment_requests_day_filters_send_together
    assert_query(
      ["fulfillment-requests", "list", "--day-start=2025-05-01", "--day-finish=2025-06-01"],
      defaults({"day_start" => "2025-05-01", "day_end" => "2025-06-01"}),
    )
  end

  def test_fulfillment_reports_passes_each_filter_through
    [
      {"--query=Tourniquet", "query", "Tourniquet"},
      {"--search=Tourniquet", "query", "Tourniquet"},
      {"--sort=created_at", "sort", "created_at"},
      {"--sort=-created_at", "sort", "-created_at"},
      {"--sort=created_at,-id", "sort", "created_at,-id"},
      {"--day-start=2025-05-01", "day_start", "2025-05-01"},
      {"--fulfillment-request-id=10", "fulfillment_request_id", "10"},
    ].each do |flag, name, value|
      assert_query(["fulfillment-reports", "list", flag], defaults({name => value}))
    end
  end

  def test_fulfillment_reports_fulfillment_request_id_accepts_an_id_larger_than_int32
    assert_query(
      ["fulfillment-reports", "list", "--fulfillment-request-id=2147483648"],
      defaults({"fulfillment_request_id" => "2147483648"}),
    )
  end

  def test_fulfillment_reports_fulfillment_request_id_refuses_invalid_values
    {"0", "-1", "abc", "1.5"}.each do |value|
      assert_usage(
        ["fulfillment-reports", "list", "--fulfillment-request-id=#{value}"],
        "--fulfillment-request-id needs a positive number",
      )
    end
  end

  def test_fulfillment_reports_day_finish_sends_both_names
    assert_query(
      ["fulfillment-reports", "list", "--day-finish=2025-06-01"],
      defaults({"day_end" => "2025-06-01", "day_finish" => "2025-06-01"}),
    )
  end

  def test_fulfillment_reports_day_filters_send_together
    assert_query(
      ["fulfillment-reports", "list", "--day-start=2025-05-01", "--day-finish=2025-06-01"],
      defaults({
        "day_start"  => "2025-05-01",
        "day_end"    => "2025-06-01",
        "day_finish" => "2025-06-01",
      }),
    )
  end

  def test_fulfillment_reports_query_and_search_are_aliases
    assert_query(
      ["fulfillment-reports", "list", "--query=Tourniquet", "--search=Tourniquet"],
      defaults({"query" => "Tourniquet"}),
    )
    assert_usage(
      ["fulfillment-reports", "list", "--query=Tourniquet", "--search=Patch"],
      "--query and --search are aliases; pass only one",
    )
  end

  def test_fulfillment_reports_dates_must_be_dates
    {"--day-start", "--day-finish"}.each do |flag|
      {"2025-13-01", "yesterday"}.each do |value|
        assert_usage(
          ["fulfillment-reports", "list", "#{flag}=#{value}"],
          "#{flag} must be a date like YYYY-MM-DD",
        )
      end
    end
  end

  def test_fulfillment_reports_help_documents_its_filters
    code, output, error = run_cli(["fulfillment-reports", "list", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    [
      "--query=TEXT",
      "--search=TEXT",
      "--sort=SORT",
      "--day-start=DATE",
      "--day-finish=DATE",
      "--fulfillment-request-id=ID",
    ].each { |flag| assert_includes output, flag }
  end

  def test_fulfillment_reports_filters_do_not_change_the_rendering
    with_server do |server|
      plain_code, plain, plain_error = run_cli(["fulfillment-reports", "list", "--format=json"], api_env(server))
      code, filtered, error = run_cli(
        ["fulfillment-reports", "list", "--format=json", "--sort=created_at"],
        api_env(server),
      )

      assert_equal 0, plain_code
      assert_empty plain_error
      assert_equal 0, code
      assert_empty error
      assert_equal plain, filtered
    end
  end

  def test_short_search_alias_sends_the_query
    [
      ["requests", "list"],
      ["fulfillment-requests", "list"],
      ["fulfillment-reports", "list"],
    ].each do |command|
      assert_query(command + ["-S", "Tourniquet"], defaults({"query" => "Tourniquet"}))
    end
  end

  def test_short_search_alias_is_documented
    [
      ["requests", "list"],
      ["fulfillment-requests", "list"],
      ["fulfillment-reports", "list"],
    ].each do |command|
      code, output, error = run_cli(command + ["--help"], no_env)

      assert_equal 0, code
      assert_empty error
      assert_includes output, "-S"
      assert_includes output, "--search=TEXT"
    end
  end

  def test_every_list_command_documents_the_shared_search_flags
    LIST_COMMANDS.each do |command|
      code, output, error = run_cli(command + ["--help"], no_env)

      assert_equal 0, code
      assert_empty error
      assert_help output, "--query=TEXT", "Search query"
      assert_help output, "--sort=SORT", "Sort order: FIELD or -FIELD, comma separated"
      assert_includes output, "--search=TEXT"
      assert_includes output, "-S"
    end
  end

  def test_every_list_command_refuses_empty_search_flags
    LIST_COMMANDS.each do |command|
      {"--query", "--search", "--sort"}.each do |flag|
        assert_usage(command + ["#{flag}="], "#{flag} needs a value")
      end
    end
  end

  def test_web_prints_the_default_url_without_calling_the_api
    WEB_COMMANDS.each do |command, path|
      with_server do |server|
        code, output, error = run_cli(command + ["--web"], api_env(server))

        assert_equal 0, code
        assert_equal "https://app.drukarmy.org.ua#{path}\n", output
        assert_empty error
        assert_empty server.calls
      end
    end
  end

  def test_web_strips_a_trailing_slash_from_the_web_url
    with_server do |server|
      code, output, error = run_cli(
        ["requests", "list", "--web"],
        api_env(server).merge({"DRAR_WEB_URL" => "https://dev.example.test/"}),
      )

      assert_equal 0, code
      assert_equal "https://dev.example.test/print-tasks\n", output
      assert_empty error
      assert_empty server.calls
    end
  end

  def test_web_wins_over_the_format
    with_server do |server|
      [
        ["--web", "--format=markdown"],
        ["--web", "--format=text"],
      ].each do |extra|
        code, output, error = run_cli(["requests", "list"] + extra, api_env(server))

        assert_equal 0, code
        assert_equal "https://app.drukarmy.org.ua/print-tasks\n", output
        assert_empty error
        assert_empty server.calls
      end
    end
  end

  def test_web_is_documented_on_every_list_command
    WEB_COMMANDS.each do |command, _path|
      code, output, error = run_cli(command + ["--help"], no_env)

      assert_equal 0, code
      assert_empty error
      assert_includes output, "--web"
    end
  end

  def test_web_still_validates_the_flags_it_is_given
    assert_usage(["requests", "list", "--web", "--page=abc"], "unknown flag --page")
    assert_usage(["requests", "list", "--web", "--type=bogus"], "--type must be one of print, soldering")
  end

  def test_empty_flag_values_are_usage_errors
    EMPTY_LIST_VALUES.each do |command, flag|
      assert_usage(command + ["#{flag}="], "#{flag} needs a value")
    end
  end

  def test_dates_are_strict
    ["2025-01-01junk", "2025-1-1"].each do |value|
      assert_usage(
        ["fulfillment-reports", "list", "--day-start=#{value}"],
        "--day-start must be a date like YYYY-MM-DD",
      )
    end
  end

  def test_date_filtering_lists_reject_invalid_dates
    [
      ["requests", "list"],
      ["fulfillment-requests", "list"],
      ["fulfillment-reports", "list"],
    ].each do |command|
      {"--day-start", "--day-finish"}.each do |flag|
        ["2025-13-01", "yesterday", "2025-1-1", "2025-01-01junk", "2025-02-29"].each do |value|
          assert_usage(
            command + ["#{flag}=#{value}"],
            "#{flag} must be a date like YYYY-MM-DD",
          )
        end
      end
    end
  end

  def test_date_filtering_lists_reject_a_day_start_after_the_day_finish
    [
      ["requests", "list"],
      ["fulfillment-requests", "list"],
      ["fulfillment-reports", "list"],
    ].each do |command|
      assert_usage(
        command + ["--day-start=2025-06-02", "--day-finish=2025-06-01"],
        "--day-start must not be after --day-finish",
      )
    end
  end

  def test_date_filtering_lists_accept_equal_day_start_and_day_finish
    assert_query(
      ["requests", "list", "--day-start=2025-06-01", "--day-finish=2025-06-01"],
      defaults({"day_start" => "2025-06-01", "day_end" => "2025-06-01"}),
    )
    assert_query(
      ["fulfillment-requests", "list", "--day-start=2025-06-01", "--day-finish=2025-06-01"],
      defaults({"day_start" => "2025-06-01", "day_end" => "2025-06-01"}),
    )
    assert_query(
      ["fulfillment-reports", "list", "--day-start=2025-06-01", "--day-finish=2025-06-01"],
      defaults({
        "day_start"  => "2025-06-01",
        "day_end"    => "2025-06-01",
        "day_finish" => "2025-06-01",
      }),
    )
  end

  def test_date_filtering_lists_document_the_day_range_flags
    [
      ["requests", "list"],
      ["fulfillment-requests", "list"],
      ["fulfillment-reports", "list"],
    ].each do |command|
      code, output, error = run_cli(command + ["--help"], no_env)

      assert_equal 0, code
      assert_empty error
      assert_help output, "--day-start=DATE", "Start date, YYYY-MM-DD"
      assert_help output, "--day-finish=DATE", "End date, YYYY-MM-DD"
    end
  end

  def test_several_request_filters_send_together
    assert_query(
      ["requests", "list", "--type=print", "--scope=medical", "--query=Tourniquet", "--special"],
      defaults({
        "type"    => "print",
        "scope"   => "medical",
        "query"   => "Tourniquet",
        "special" => "true",
      }),
    )
  end

  def test_several_fulfillment_request_filters_send_together
    assert_query(
      ["fulfillment-requests", "list", "--archived=true", "--request-id=5", "--product-code=ABC", "--request-type=print"],
      defaults({
        "archived"     => "true",
        "request_id"   => "5",
        "product_code" => "ABC",
        "request_type" => "print",
      }),
    )
  end

  def test_requests_page_size_cap_paginates
    with_server do |server|
      server.request_records.clear
      60.times { |index| server.request_records << JSON.parse(%({"id": #{index + 1}})) }

      code, output, error = run_cli(["requests", "list", "--limit=50", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal 50, JSON.parse(output).as_a.size
      assert_equal ["page=1&per_page=50"], server.calls.map { |call| call.query || "" }

      server.calls.clear
      code, output, error = run_cli(["requests", "list", "--limit=51", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal 51, JSON.parse(output).as_a.size
      assert_equal ["page=1&per_page=50", "page=2&per_page=50"], server.calls.map { |call| call.query || "" }
    end
  end

  def test_fulfillment_requests_page_size_cap_paginates
    with_server do |server|
      server.fulfillment_request_records.clear
      120.times { |index| server.fulfillment_request_records << JSON.parse(%({"id": #{index + 1}})) }

      code, output, error = run_cli(["fulfillment-requests", "list", "--limit=100", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal 100, JSON.parse(output).as_a.size
      assert_equal ["page=1&per_page=100"], server.calls.map { |call| call.query || "" }

      server.calls.clear
      code, output, error = run_cli(["fulfillment-requests", "list", "--limit=101", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal 101, JSON.parse(output).as_a.size
      assert_equal ["page=1&per_page=100", "page=2&per_page=100"], server.calls.map { |call| call.query || "" }
    end
  end

  def test_fulfillment_reports_page_size_cap_paginates
    with_server do |server|
      server.fulfillment_report_records.clear
      120.times { |index| server.fulfillment_report_records << JSON.parse(%({"id": #{index + 1}})) }

      code, output, error = run_cli(["fulfillment-reports", "list", "--limit=100", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal 100, JSON.parse(output).as_a.size
      assert_equal ["page=1&per_page=100"], server.calls.map { |call| call.query || "" }

      server.calls.clear
      code, output, error = run_cli(["fulfillment-reports", "list", "--limit=101", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal 101, JSON.parse(output).as_a.size
      assert_equal ["page=1&per_page=100", "page=2&per_page=100"], server.calls.map { |call| call.query || "" }
    end
  end

  def test_requests_day_filters_apply_to_every_page
    with_server do |server|
      server.request_records.clear
      60.times { |index| server.request_records << JSON.parse(%({"id": #{index + 1}})) }

      code, output, error = run_cli(
        ["requests", "list", "--limit=51", "--day-start=2025-05-01", "--day-finish=2025-06-01", "--format=json"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal 51, JSON.parse(output).as_a.size
      assert_equal [
        {"page" => "1", "per_page" => "50", "day_start" => "2025-05-01", "day_end" => "2025-06-01"},
        {"page" => "2", "per_page" => "50", "day_start" => "2025-05-01", "day_end" => "2025-06-01"},
      ], server.calls.map { |call| URI::Params.parse(call.query || "").to_h }
    end
  end

  def test_fulfillment_requests_day_filters_apply_to_every_page
    with_server do |server|
      server.fulfillment_request_records.clear
      120.times { |index| server.fulfillment_request_records << JSON.parse(%({"id": #{index + 1}})) }

      code, output, error = run_cli(
        ["fulfillment-requests", "list", "--limit=101", "--day-start=2025-05-01", "--day-finish=2025-06-01", "--format=json"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal 101, JSON.parse(output).as_a.size
      assert_equal [
        {"page" => "1", "per_page" => "100", "day_start" => "2025-05-01", "day_end" => "2025-06-01"},
        {"page" => "2", "per_page" => "100", "day_start" => "2025-05-01", "day_end" => "2025-06-01"},
      ], server.calls.map { |call| URI::Params.parse(call.query || "").to_h }
    end
  end

  def test_fulfillment_reports_day_filters_apply_to_every_page
    with_server do |server|
      server.fulfillment_report_records.clear
      120.times { |index| server.fulfillment_report_records << JSON.parse(%({"id": #{index + 1}})) }

      code, output, error = run_cli(
        ["fulfillment-reports", "list", "--limit=101", "--day-start=2025-05-01", "--day-finish=2025-06-01", "--format=json"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_equal 101, JSON.parse(output).as_a.size
      assert_equal [
        {"page" => "1", "per_page" => "100", "day_start" => "2025-05-01", "day_end" => "2025-06-01", "day_finish" => "2025-06-01"},
        {"page" => "2", "per_page" => "100", "day_start" => "2025-05-01", "day_end" => "2025-06-01", "day_finish" => "2025-06-01"},
      ], server.calls.map { |call| URI::Params.parse(call.query || "").to_h }
    end
  end

  def test_printers_page_size_cap_paginates
    with_server do |server|
      server.printer_records.clear
      120.times { |index| server.printer_records << JSON.parse(%({"id": #{index + 1}})) }

      code, output, error = run_cli(["printers", "list", "--limit=100", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal 100, JSON.parse(output).as_a.size
      assert_equal ["page=1&per_page=100"], server.calls.map { |call| call.query || "" }

      server.calls.clear
      code, output, error = run_cli(["printers", "list", "--limit=101", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal 101, JSON.parse(output).as_a.size
      assert_equal ["page=1&per_page=100", "page=2&per_page=100"], server.calls.map { |call| call.query || "" }
    end
  end

  def test_a_bare_boolean_does_not_swallow_the_next_flag
    assert_query(
      ["requests", "list", "--special", "--type=print"],
      defaults({"special" => "true", "type" => "print"}),
    )
    assert_query(
      ["fulfillment-requests", "list", "--archived", "--request-id=5"],
      defaults({"archived" => "true", "request_id" => "5"}),
    )
  end
end
