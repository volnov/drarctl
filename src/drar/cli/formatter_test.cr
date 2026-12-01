require "minitest/autorun"

require "./formatters"

# :nodoc:
class CLIFormatterTest < Minitest::Test
  def test_a_name_resolves_to_the_format_that_spells_it
    assert Drar::CLI::Formatter.for?("text").is_a?(Drar::CLI::TextFormatter)
    assert Drar::CLI::Formatter.for?("json").is_a?(Drar::CLI::JSONFormatter)
    assert Drar::CLI::Formatter.for?("markdown").is_a?(Drar::CLI::MarkdownFormatter)
  end

  def test_a_name_no_format_answers_to_resolves_to_nothing
    assert_nil Drar::CLI::Formatter.for?("yaml")
    assert_nil Drar::CLI::Formatter.for?("")
  end

  def test_a_name_spelled_another_way_is_no_name
    assert_nil Drar::CLI::Formatter.for?("TEXT")
    assert_nil Drar::CLI::Formatter.for?("Markdown")
    assert_nil Drar::CLI::Formatter.for?(" json")
  end

  def test_the_names_are_what_the_help_lists
    assert_equal ["text", "json", "markdown"], Drar::CLI::Formatter.names
  end

  def test_the_default_is_one_of_the_names
    assert_includes Drar::CLI::Formatter.names, Drar::CLI::Formatter::DEFAULT
    assert_equal "text", Drar::CLI::Formatter::DEFAULT
  end
end
