require "minitest/autorun"

require "../cli"
require "./test_helper"

# :nodoc:
class CLICompletionTest < Minitest::Test
  include Drar::CLI::TestHelper

  def no_env : Hash(String, String)
    Hash(String, String).new
  end

  # Runs `drarctl completion <shell>` and returns the script it wrote.
  def completion(shell : String) : String
    code, output, error = run_cli(["completion", shell], no_env)

    assert_equal 0, code
    assert_empty error
    refute_empty output
    output
  end

  # The script without its generated comment header: the lines a shell runs.
  def executable_body(output : String) : String
    output.lines.reject(&.lstrip.starts_with?('#')).join("\n")
  end

  # The comment header: what the script documents about itself.
  def comment_header(output : String) : String
    output.lines.select(&.lstrip.starts_with?('#')).join("\n")
  end

  # Asserts *word* is in *text* as a whole word, so `requests` is not covered
  # by `fulfillment-requests` nor `get` by `together`.
  def assert_mentions(text : String, word : String)
    pattern = /(?<![[:alnum:]_-])#{Regex.escape(word)}(?![[:alnum:]_-])/

    assert_match pattern, text, "expected the completion to mention #{word.inspect}"
  end

  # Every resource the CLI ships.
  def assert_lists_every_resource(body : String)
    assert_mentions body, "auth"
    assert_mentions body, "requests"
    assert_mentions body, "printers"
    assert_mentions body, "printer-manufacturers"
    assert_mentions body, "printer-models"
    assert_mentions body, "fulfillment-requests"
    assert_mentions body, "fulfillment-reports"
    assert_mentions body, "discussion-threads"
    assert_mentions body, "discussion-answers"
    assert_mentions body, "discussion-comments"
    assert_mentions body, "notifications"
  end

  # Every action a resource declares.
  def assert_lists_every_action(body : String)
    assert_mentions body, "login"
    assert_mentions body, "me"
    assert_mentions body, "logout"
    assert_mentions body, "list"
    assert_mentions body, "get"
    assert_mentions body, "create"
    assert_mentions body, "update"
    assert_mentions body, "delete"
    assert_mentions body, "cancel"
    assert_mentions body, "archive"
    assert_mentions body, "upload"
    assert_mentions body, "remove"
    refute_includes body, "attach-image"
    refute_includes body, "remove-image"
    assert_mentions body, "like"
    assert_mentions body, "dislike"
    assert_mentions body, "read"
  end

  # The words that are not a resource: the meta commands.
  def assert_lists_meta_commands(body : String)
    assert_mentions body, "help"
    assert_mentions body, "info"
    assert_mentions body, "version"
    assert_mentions body, "completion"
  end

  def assert_lists_every_command(body : String)
    assert_lists_every_resource body
    assert_lists_every_action body
    assert_lists_meta_commands body
  end

  # The flags in the form zsh and bash write them.
  def assert_covers_the_long_flags(body : String)
    assert_includes body, "--client-id"
    assert_includes body, "--scope"
    assert_includes body, "--limit"
    assert_includes body, "--model"
    assert_includes body, "--filament-size"
    assert_includes body, "--file"
    assert_includes body, "--api-url"
    assert_includes body, "--format"
    assert_includes body, "--color"
    assert_includes body, "--no-color"
    assert_includes body, "--verbose"
    assert_includes body, "--insecure"
    assert_includes body, "--help"
    assert_includes body, "--version"
  end

  # The flags in the form fish writes them: `-l` for a long name, `-s` for a
  # short one.
  def assert_covers_the_fish_flags(body : String)
    assert_includes body, "-l client-id"
    assert_includes body, "-l scope"
    assert_includes body, "-l limit"
    assert_includes body, "-l model"
    assert_includes body, "-l filament-size"
    assert_includes body, "-l file"
    assert_includes body, "-l api-url"
    assert_includes body, "-l format"
    assert_includes body, "-l color"
    assert_includes body, "-l no-color"
    assert_includes body, "-l verbose"
    assert_includes body, "-l insecure"
    assert_includes body, "-l help"
    assert_includes body, "-s h"
    assert_includes body, "-l version"
  end

  # One `case` branch of the zsh script, from its label through the closing
  # `;;`.
  def zsh_block(body : String, label : String) : String
    lines = body.lines
    start = lines.index { |line| line.strip == label }
    return "" unless start

    block = [] of String
    lines[start..].each do |line|
      block << line
      break if line.strip == ";;"
    end
    block.join("\n")
  end

  # The words a bash `case` branch assigns to `actions`.
  def bash_actions(body : String, resource : String) : String
    line = body.lines.find { |candidate| candidate.strip.starts_with?("#{resource}) actions=") }
    return "" unless line

    line.split('"')[1]? || ""
  end

  # The words a fish script completes for *command*.
  def fish_targets(body : String, command : String) : Array(String)
    body.lines.compact_map do |line|
      next unless line.includes?("__fish_seen_subcommand_from #{command};")

      line.split(" -a ")[1]?.try(&.split(' ').first)
    end
  end

  # zsh's `_arguments` specs for the commands that take an argument, and none
  # for a command that takes none.
  def assert_zsh_positional_arguments(body : String)
    assert_includes zsh_block(body, "'requests get')"), "'1:id:'"
    assert_includes zsh_block(body, "'fulfillment-requests update')"), "'1:id:'"
    refute_includes zsh_block(body, "'auth me')"), "'1:id:'"
  end

  # The header names the argument of the commands that take one, which is
  # all the documentation bash and fish give it.
  def assert_header_documents_positional_arguments(output : String)
    header = comment_header(output)

    assert_includes header, "requests get <id>"
    assert_includes header, "fulfillment-requests update <id>"
    refute_includes header, "auth me <id>"
  end

  def test_zsh_completion_is_a_script_covering_the_cli
    output = completion("zsh")
    body = executable_body(output)

    assert output.starts_with?("#compdef drarctl"), "expected the zsh script to start with #compdef drarctl"
    assert_lists_every_command body
    assert_covers_the_long_flags body
    assert_zsh_positional_arguments body
  end

  def test_zsh_completion_completes_meta_commands
    body = executable_body(completion("zsh"))

    shells = zsh_block(body, "completion)")
    assert_includes shells, "'zsh:"
    assert_includes shells, "'bash:"
    assert_includes shells, "'fish:"

    help = zsh_block(body, "help)")
    assert_includes help, "'completion:"
    refute_includes help, "'help:"
    refute_includes help, "'version:"
  end

  def test_zsh_optional_boolean_flag_takes_only_an_attached_value
    body = executable_body(completion("zsh"))

    # zsh's `_arguments`: `-optname=-` means the value must follow an equals
    # sign in the same word. `-optname=` would also take the next word and
    # `-optname+` the next word or the same one.
    assert_includes body, "'--unread=-["
    assert_includes body, "::unread:(true false)"
    refute_includes body, "'--unread=["
    refute_includes body, "'--unread+["
  end

  def test_bash_completion_is_a_script_covering_the_cli
    output = completion("bash")
    body = executable_body(output)

    assert_match(/complete[^\n]*-F[[:space:]]+_drarctl[^\n]*drarctl/, body)
    assert_lists_every_command body
    assert_covers_the_long_flags body
    assert_header_documents_positional_arguments output
  end

  def test_bash_completion_completes_meta_commands
    body = executable_body(completion("bash"))

    shells = bash_actions(body, "completion")
    assert_includes shells, "zsh"
    assert_includes shells, "bash"
    assert_includes shells, "fish"

    help = bash_actions(body, "help")
    assert_includes help, "completion"
    refute_includes help, "help"
    refute_includes help, "version"
  end

  def test_fish_completion_is_a_script_covering_the_cli
    output = completion("fish")
    body = executable_body(output)

    assert_includes body, "complete -c drarctl"
    assert_lists_every_command body
    assert_covers_the_fish_flags body
    assert_header_documents_positional_arguments output
  end

  def test_fish_completion_completes_meta_commands
    body = executable_body(completion("fish"))

    shells = fish_targets(body, "completion")
    assert_includes shells, "zsh"
    assert_includes shells, "bash"
    assert_includes shells, "fish"

    help = fish_targets(body, "help")
    assert_includes help, "completion"
    refute_includes help, "help"
    refute_includes help, "version"
  end

  def test_completion_help_names_every_shell
    code, output, error = run_cli(["completion", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "zsh"
    assert_includes output, "bash"
    assert_includes output, "fish"
  end

  def test_completion_without_a_shell_names_the_accepted_ones
    code, output, error = run_cli(["completion"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_includes error, "zsh"
    assert_includes error, "bash"
    assert_includes error, "fish"
  end

  def test_completion_refuses_an_unknown_shell
    code, output, error = run_cli(["completion", "powershell"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_includes error, "powershell"
  end

  def test_completion_takes_one_shell_at_most
    code, output, error = run_cli(["completion", "zsh", "extra"], no_env)

    assert_equal 2, code
    assert_empty output
    refute_empty error
    refute_includes error, "unknown resource"
  end

  def test_the_program_help_lists_completion
    code, output, error = run_cli(["--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_match(/completion:?\s+Generate shell completion scripts/, output)
  end

  def test_help_completion_shows_how_to_install_it
    code, output, error = run_cli(["help", "completion"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_includes output, "drarctl completion zsh"
    assert_includes output, "drarctl completion bash"
  end
end
