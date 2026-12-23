require "json"
require "minitest/autorun"

require "../cli"
require "./test_helper"

# An output stream that reports itself as an interactive terminal.
class FakeTTY < IO::FileDescriptor
  def tty? : Bool
    true
  end
end

# :nodoc:
class CLIColorTest < Minitest::Test
  include Drar::CLI::TestHelper

  RESET  = "\e[0m"
  BOLD   = "\e[1m"
  UNDER  = "\e[4m"
  KEY    = "\e[1;34m"
  ACCENT = "\e[1;36m"
  TIME   = "\e[2m"
  DIM    = "\e[2m"
  BOOL   = "\e[33m"

  def no_env : Hash(String, String)
    Hash(String, String).new
  end

  def parse_options(args : Array(String), env : Hash(String, String) = Hash(String, String).new) : Drar::CLI::Options
    Drar::CLI::Options.parse(args, env)
  end

  def env_with(server : Drar::Fake::Server, extra : Hash(String, String)) : Hash(String, String)
    api_env(server).merge(extra)
  end

  def single_line(key : String, value : String, width : Int32 = 13) : String
    "#{KEY}#{key}#{RESET}#{" " * (width - key.size + 2)}#{value}"
  end

  def run_cli_on_tty(
    args : Array(String),
    env : Hash(String, String),
  ) : {Int32, String, String}
    reader, writer = IO.pipe
    begin
      output = FakeTTY.new(writer.fd, close_on_finalize: false)
      code, _captured, error = run_cli(args, env, output: output)
      writer.close
      printed = reader.gets_to_end
      reader.close
      {code, printed, error}
    ensure
      writer.close unless writer.closed?
      reader.close unless reader.closed?
    end
  end

  def test_the_color_mode_defaults_to_auto
    options = parse_options(["requests", "list"])

    assert_nil options.color
    assert_equal "auto", options.color_mode
  end

  def test_the_color_flags_set_true_and_false
    colored = parse_options(["requests", "list", "--color"])
    plain = parse_options(["requests", "list", "--no-color"])

    assert_equal true, colored.color
    assert_equal "always", colored.color_mode
    assert_equal false, plain.color
    assert_equal "never", plain.color_mode
  end

  def test_the_last_color_flag_wins
    no_color = parse_options(["requests", "list", "--color", "--no-color"])
    color = parse_options(["requests", "list", "--no-color", "--color"])

    assert_equal false, no_color.color
    assert_equal "never", no_color.color_mode
    assert_equal true, color.color
    assert_equal "always", color.color_mode
  end

  def test_the_color_flags_are_global_wherever_they_appear
    [
      ["--color", "requests", "list"],
      ["requests", "--color", "list"],
      ["requests", "list", "--color"],
      ["requests", "get", "1", "--color"],
    ].each do |args|
      assert_equal "always", parse_options(args).color_mode
    end

    [
      ["--no-color", "requests", "list"],
      ["requests", "--no-color", "list"],
      ["requests", "list", "--no-color"],
      ["requests", "get", "1", "--no-color"],
    ].each do |args|
      assert_equal "never", parse_options(args).color_mode
    end
  end

  def test_the_formatter_gets_the_color_mode_selected
    always = parse_options(["requests", "list", "--color"]).formatter
    never = parse_options(["requests", "list", "--no-color"]).formatter
    auto = parse_options(["requests", "list"]).formatter

    assert_equal "always", always.as(Drar::CLI::TextFormatter).color_mode
    assert_equal "never", never.as(Drar::CLI::TextFormatter).color_mode
    assert_equal "auto", auto.as(Drar::CLI::TextFormatter).color_mode
  end

  def test_color_flags_with_values_are_unknown_flags
    ["--color=always", "--color=auto", "--no-color=1"].each do |flag|
      error = assert_raises(Drar::CLI::UsageError) do
        parse_options(["requests", "list", flag])
      end

      assert_equal "unknown flag #{flag}", error.message.to_s
    end
  end

  def test_drar_color_environment_is_ignored
    options = parse_options(["requests", "list"], {"DRAR_COLOR" => "always"})

    assert_nil options.color
    assert_equal "auto", options.color_mode
    assert_equal "auto", parse_options(["requests", "list"], {"DRAR_COLOR" => "rainbow"}).color_mode
  end

  def test_auto_colorizes_output_on_a_tty
    with_server do |server|
      code, output, error = run_cli_on_tty(["requests", "list"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "#{BOLD}#{UNDER}ID#{RESET}"
      assert_includes output, "#{ACCENT}1#{RESET}"
      assert_includes output, "#{TIME}2026-11-30T10:00:00Z#{RESET}"
    end
  end

  def test_color_flag_colorizes_output_on_a_tty
    with_server do |server|
      code, output, error = run_cli_on_tty(
        ["requests", "list", "--color"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      assert_includes output, "#{BOLD}#{UNDER}ID#{RESET}"
      assert_includes output, "#{ACCENT}1#{RESET}"
    end
  end

  def test_no_color_flag_keeps_output_plain_on_a_tty
    with_server do |server|
      code, output, error = run_cli_on_tty(
        ["requests", "list", "--no-color"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      refute_includes output, "\e["
      assert_includes output, "ID  TYPE   QUANTITY"
    end
  end

  def test_no_color_disables_auto_on_a_tty
    with_server do |server|
      code, output, error = run_cli_on_tty(
        ["requests", "list"],
        env_with(server, {"NO_COLOR" => "1"}),
      )

      assert_equal 0, code
      assert_empty error
      refute_includes output, "\e["
      assert_includes output, "ID  TYPE   QUANTITY"
    end
  end

  def test_empty_no_color_does_not_disable_auto_on_a_tty
    with_server do |server|
      code, output, error = run_cli_on_tty(
        ["requests", "list"],
        env_with(server, {"NO_COLOR" => ""}),
      )

      assert_equal 0, code
      assert_empty error
      assert_includes output, "#{BOLD}#{UNDER}ID#{RESET}"
      assert_includes output, "#{ACCENT}1#{RESET}"
    end
  end

  def test_clicolor_zero_disables_auto_on_a_tty
    with_server do |server|
      code, output, error = run_cli_on_tty(
        ["requests", "list"],
        env_with(server, {"CLICOLOR" => "0"}),
      )

      assert_equal 0, code
      assert_empty error
      refute_includes output, "\e["
      assert_includes output, "ID  TYPE   QUANTITY"
    end
  end

  def test_auto_is_plain_when_stdout_is_not_a_terminal
    with_server do |server|
      code, output, error = run_cli(["requests", "list"], api_env(server))

      assert_equal 0, code
      assert_empty error
      refute_includes output, "\e["
      assert_includes output, "ID  TYPE   QUANTITY  PRODUCT"
    end
  end

  def test_color_flag_colorizes_a_list_on_a_pipe
    with_server do |server|
      code, output, error = run_cli(["requests", "list", "--color"], api_env(server))

      expected = [
        "#{DIM}Showing 2 of 2 requests#{RESET}",
        "#{BOLD}#{UNDER}ID#{RESET}  #{BOLD}#{UNDER}TYPE#{RESET}   #{BOLD}#{UNDER}QUANTITY#{RESET}  #{BOLD}#{UNDER}PRODUCT#{RESET}     #{BOLD}#{UNDER}PROGRESS#{RESET}  #{BOLD}#{UNDER}DEADLINE_DATE#{RESET}  #{BOLD}#{UNDER}REGION#{RESET}  #{BOLD}#{UNDER}COUNTRY#{RESET}  #{BOLD}#{UNDER}CREATED_AT#{RESET}",
        "--  -----  --------  ----------  --------  -------------  ------  -------  --------------------",
        "#{ACCENT}1#{RESET}   print        10  #{ACCENT}Tourniquet#{RESET}                                            #{TIME}2026-11-30T10:00:00Z#{RESET}",
        "#{ACCENT}2#{RESET}   print         5  #{ACCENT}Patch#{RESET}                                                 #{TIME}2026-11-30T11:00:00Z#{RESET}",
      ].join("\n") + "\n"

      assert_equal 0, code
      assert_empty error
      assert_equal expected, output
    end
  end

  def test_color_flag_beats_environment
    with_server do |server|
      code, output, error = run_cli(
        ["requests", "list", "--color"],
        env_with(server, {"NO_COLOR" => "1", "CLICOLOR" => "0", "CLICOLOR_FORCE" => "0"}),
      )

      assert_equal 0, code
      assert_empty error
      assert_includes output, "#{ACCENT}1#{RESET}"
    end
  end

  def test_color_flag_beats_environment_on_a_tty
    with_server do |server|
      code, output, error = run_cli_on_tty(
        ["requests", "list", "--color"],
        env_with(server, {"NO_COLOR" => "1", "CLICOLOR" => "0"}),
      )

      assert_equal 0, code
      assert_empty error
      assert_includes output, "#{ACCENT}1#{RESET}"
    end
  end

  def test_no_color_flag_keeps_a_list_plain_even_when_forced_by_environment
    with_server do |server|
      code, output, error = run_cli(
        ["requests", "list", "--no-color"],
        env_with(server, {"CLICOLOR_FORCE" => "1"}),
      )

      assert_equal 0, code
      assert_empty error
      refute_includes output, "\e["
      assert_includes output, "ID  TYPE   QUANTITY  PRODUCT"
    end
  end

  def test_no_color_flag_beats_clicolor_force_on_a_tty
    with_server do |server|
      code, output, error = run_cli_on_tty(
        ["requests", "list", "--no-color"],
        env_with(server, {"CLICOLOR_FORCE" => "1"}),
      )

      assert_equal 0, code
      assert_empty error
      refute_includes output, "\e["
    end
  end

  def test_drar_color_environment_is_ignored_at_the_cli
    with_server do |server|
      code, output, error = run_cli(
        ["requests", "list"],
        env_with(server, {"DRAR_COLOR" => "always"}),
      )

      assert_equal 0, code
      assert_empty error
      refute_includes output, "\e["
    end
  end

  def test_drar_color_environment_is_ignored_on_a_tty
    with_server do |server|
      code, output, error = run_cli_on_tty(
        ["requests", "list"],
        env_with(server, {"DRAR_COLOR" => "never"}),
      )

      assert_equal 0, code
      assert_empty error
      assert_includes output, "#{ACCENT}1#{RESET}"
    end
  end

  def test_clicolor_force_colorizes_auto_on_a_pipe
    with_server do |server|
      code, output, error = run_cli(
        ["requests", "list"],
        env_with(server, {"CLICOLOR_FORCE" => "1"}),
      )

      assert_equal 0, code
      assert_empty error
      assert_includes output, "#{BOLD}#{UNDER}ID#{RESET}"
      assert_includes output, "#{ACCENT}1#{RESET}"
    end
  end

  def test_clicolor_force_zero_does_not_force_color
    with_server do |server|
      code, output, error = run_cli(
        ["requests", "list"],
        env_with(server, {"CLICOLOR_FORCE" => "0"}),
      )

      assert_equal 0, code
      assert_empty error
      refute_includes output, "\e["
    end
  end

  def test_no_color_disables_auto_color_even_when_clicolor_force_is_set
    with_server do |server|
      code, output, error = run_cli(
        ["requests", "list"],
        env_with(server, {"NO_COLOR" => "1", "CLICOLOR_FORCE" => "1"}),
      )

      assert_equal 0, code
      assert_empty error
      refute_includes output, "\e["
      assert_includes output, "ID  TYPE   QUANTITY  PRODUCT"
    end
  end

  def test_empty_no_color_does_not_disable_clicolor_force
    with_server do |server|
      code, output, error = run_cli(
        ["requests", "list"],
        env_with(server, {"NO_COLOR" => "", "CLICOLOR_FORCE" => "1"}),
      )

      assert_equal 0, code
      assert_empty error
      assert_includes output, "#{ACCENT}1#{RESET}"
    end
  end

  def test_clicolor_zero_keeps_auto_plain
    with_server do |server|
      code, output, error = run_cli(
        ["requests", "list"],
        env_with(server, {"CLICOLOR" => "0"}),
      )

      assert_equal 0, code
      assert_empty error
      refute_includes output, "\e["
    end
  end

  def test_the_color_flags_are_accepted_before_or_after_the_resource_and_action
    with_server do |server|
      [
        ["--color", "requests", "list"],
        ["requests", "--color", "list"],
        ["requests", "list", "--color"],
      ].each do |args|
        code, output, error = run_cli(args, api_env(server))

        assert_equal 0, code
        assert_empty error
        assert_includes output, "#{ACCENT}1#{RESET}"
      end

      [
        ["--no-color", "requests", "list"],
        ["requests", "--no-color", "list"],
        ["requests", "list", "--no-color"],
      ].each do |args|
        code, output, error = run_cli(args, api_env(server))

        assert_equal 0, code
        assert_empty error
        refute_includes output, "\e["
      end
    end
  end

  def test_the_last_color_flag_wins_at_the_cli
    with_server do |server|
      code, output, error = run_cli(["requests", "list", "--no-color", "--color"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "#{ACCENT}1#{RESET}"

      code, output, error = run_cli(["requests", "list", "--color", "--no-color"], api_env(server))

      assert_equal 0, code
      assert_empty error
      refute_includes output, "\e["
    end
  end

  def test_me_in_color_writes_styled_keys_and_semantic_values
    with_server do |server|
      code, output, error = run_cli(["auth", "me", "--color"], api_env(server))

      expected = [
        single_line("user_id", "#{ACCENT}1#{RESET}"),
        single_line("connection_id", "#{ACCENT}2#{RESET}"),
        single_line("client_id", "#{ACCENT}#{Drar::Fake::Server::CLIENT_ID}#{RESET}"),
        single_line("scope", "user read:requests"),
        single_line("expires_at", "#{TIME}2026-11-30T23:00:00Z#{RESET}"),
      ].join("\n") + "\n"

      assert_equal 0, code
      assert_empty error
      assert_equal expected, output
    end
  end

  def test_requests_get_in_color_styles_an_id_and_a_timestamp
    with_server do |server|
      code, output, error = run_cli(["requests", "get", "1", "--color"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "#{KEY}id#{RESET}          #{ACCENT}1#{RESET}"
      assert_includes output, "#{KEY}created_at#{RESET}  #{TIME}2026-11-30T10:00:00Z#{RESET}"
      assert_includes output, "#{KEY}type#{RESET}        print\n"
      assert_includes output, "#{BOLD}product#{RESET}\n"
      assert_includes output, "#{BOLD}print_specs#{RESET}\n"
      assert_includes output, "  - #{KEY}name#{RESET}: Tourniquet\n"
      assert_includes output, "  - #{KEY}name#{RESET}: Patch\n"
    end
  end

  def test_requests_get_in_color_styles_print_details_values
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 7, "type": "print", "state": "confirmed", "quantity": "1", "product": {"name_uk": "Tourniquet"}, "print_details": {"supports": false, "post_processings": [false, true], "latest_print_spec_file_updated_at": "2026-11-23T09:18:58Z"}, "created_at": "2026-11-30T10:00:00Z"}))

      code, output, error = run_cli(["requests", "get", "7", "--color"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "#{BOLD}product#{RESET}\n"
      assert_includes output, "#{BOLD}print_details#{RESET}\n"
      assert_includes output, "  #{KEY}supports#{RESET}#{" " * (33 - "supports".size + 2)}#{BOOL}false#{RESET}"
      assert_includes output, "#{BOOL}false#{RESET}, #{BOOL}true#{RESET}"
      assert_includes output, "#{TIME}2026-11-23T09:18:58Z#{RESET}"
    end
  end

  def test_requests_get_in_color_bolds_location_and_progress_section_titles
    with_server do |server|
      server.request_records << JSON.parse(%({"id": 8, "type": "print", "state": "confirmed", "quantity": "5", "product": {"name_uk": "Tourniquet"}, "location": {"city": "Kyiv"}, "printed": 2, "reserved": 1, "shipped": 1, "created_at": "2026-11-30T10:00:00Z"}))

      code, output, error = run_cli(["requests", "get", "8", "--color"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_includes output, "#{BOLD}location#{RESET}\n"
      assert_includes output, "#{BOLD}progress#{RESET}\n"
    end
  end

  def test_json_stays_plain_with_color_flag
    with_server do |server|
      code, output, error = run_cli(
        ["requests", "list", "--format=json", "--color"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      refute_includes output, "\e["
      assert_equal 2, JSON.parse(output).as_a.size
    end
  end

  def test_markdown_stays_plain_with_color_flag
    with_server do |server|
      code, output, error = run_cli(
        ["requests", "list", "--format=markdown", "--color"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      refute_includes output, "\e["
      assert_includes output, "| id  | type  | quantity"
    end
  end

  def test_color_flags_with_values_are_unknown_flags_before_any_request
    with_server do |server|
      ["--color=always", "--color=auto", "--no-color=1"].each do |flag|
        code, output, error = run_cli(
          ["requests", "list", flag],
          api_env(server),
        )

        assert_equal 2, code
        assert_empty output
        assert_equal "drarctl: unknown flag #{flag}\n", error
      end
      assert_empty server.calls
    end
  end

  def test_program_help_lists_color_flags_without_drar_color
    [["--help"], ["help"]].each do |args|
      code, output, error = run_cli(args, no_env)

      assert_equal 0, code
      assert_empty error
      assert_includes output, "--color"
      assert_includes output, "--no-color"
      assert_includes output, "Colorize text output"
      assert_includes output, "Do not colorize text output"
      refute_includes output, "--color=MODE"
      refute_includes output, "DRAR_COLOR"
    end
  end

  def test_action_help_lists_color_flags_without_drar_color
    code, output, error = run_cli(["requests", "list", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "--color"
    assert_includes output, "--no-color"
    refute_includes output, "DRAR_COLOR"
  end
end
