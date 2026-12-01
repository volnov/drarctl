require "minitest/autorun"

require "../formatters"

# :nodoc:
class CLIMarkdownFormatterTest < Minitest::Test
  def records : Array(Drar::CLI::Record)
    [
      Drar::CLI::Record{"id" => "fake-1", "name" => "Foo", "tags" => ["api", "sms"]},
      Drar::CLI::Record{"id" => "2", "name" => nil, "tags" => nil},
    ]
  end

  def formatted(records : Array(Drar::CLI::Record)) : String
    io = IO::Memory.new
    Drar::CLI::MarkdownFormatter.new.list io, records

    io.to_s
  end

  def test_a_list_is_a_table_with_a_header_row
    expected = <<-MARKDOWN
      | id     | name | tags     |
      | ------ | ---- | -------- |
      | fake-1 | Foo  | api, sms |
      | 2      |      |          |
      MARKDOWN

    assert_equal "#{expected}\n", formatted(records)
  end

  def test_no_records_write_nothing
    assert_empty formatted([] of Drar::CLI::Record)
  end

  def test_a_pipe_in_a_value_is_escaped
    expected = <<-MARKDOWN
      | id     | name       | tags |
      | ------ | ---------- | ---- |
      | 5f7b1f | Foo \\| Bar | a\\|b |
      MARKDOWN

    piped = Drar::CLI::Record{"id" => "5f7b1f", "name" => "Foo | Bar", "tags" => ["a|b"]}

    assert_equal "#{expected}\n", formatted([piped])
  end

  def test_one_record_is_a_table_of_its_own
    io = IO::Memory.new
    Drar::CLI::MarkdownFormatter.new.single io, Drar::CLI::Record{"id" => "5f7b1f"}

    expected = <<-MARKDOWN
      | id     |
      | ------ |
      | 5f7b1f |
      MARKDOWN

    assert_equal "#{expected}\n", io.to_s
  end

  def test_a_short_column_is_widened_for_the_rule
    io = IO::Memory.new
    Drar::CLI::MarkdownFormatter.new.list io, [Drar::CLI::Record{"n" => "1"}]

    expected = <<-MARKDOWN
      | n   |
      | --- |
      | 1   |
      MARKDOWN

    assert_equal "#{expected}\n", io.to_s
  end
end
