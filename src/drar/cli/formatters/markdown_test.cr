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

  def test_numeric_columns_are_right_aligned_with_a_colon_rule
    records = [
      Drar::CLI::Record{"id" => "1", "quantity" => "5", "name" => "Foo"},
      Drar::CLI::Record{"id" => "22", "quantity" => "100", "name" => "Bar"},
      Drar::CLI::Record{"id" => "333", "name" => "Baz"},
    ]

    expected = <<-MARKDOWN
      | id  | quantity | name |
      | --- | -------: | ---- |
      | 1   |        5 | Foo  |
      | 22  |      100 | Bar  |
      | 333 |          | Baz  |
      MARKDOWN

    assert_equal "#{expected}\n", formatted(records)
  end

  def test_numeric_headers_are_right_aligned_to_a_wider_column
    records = [
      Drar::CLI::Record{"count" => "1234567"},
      Drar::CLI::Record{"count" => "7"},
    ]

    expected = <<-MARKDOWN
      |   count |
      | ------: |
      | 1234567 |
      |       7 |
      MARKDOWN

    assert_equal "#{expected}\n", formatted(records)
  end

  def test_identifier_tokens_keep_a_numeric_word_left_aligned
    records = [
      Drar::CLI::Record{"count" => "7", "request_count" => "9", "sku_count" => "3", "total" => "12"},
      Drar::CLI::Record{"count" => "1", "request_count" => "20", "sku_count" => "40", "total" => "5"},
    ]

    expected = <<-MARKDOWN
      | count | request_count | sku_count | total |
      | ----: | ------------- | --------- | ----: |
      |     7 | 9             | 3         |    12 |
      |     1 | 20            | 40        |     5 |
      MARKDOWN

    assert_equal "#{expected}\n", formatted(records)
  end

  def test_a_numeric_column_rule_ends_with_a_colon
    expected = <<-MARKDOWN
      | cost |
      | ---: |
      |    1 |
      MARKDOWN

    assert_equal "#{expected}\n", formatted([Drar::CLI::Record{"cost" => "1"}])
  end

  def test_a_newline_in_a_cell_becomes_br_and_the_width_follows
    records = [
      Drar::CLI::Record{"id" => "1", "quantity" => "5", "product" => "Tourniquet\nStandard"},
      Drar::CLI::Record{"id" => "22", "quantity" => "100", "product" => "Patch"},
    ]

    expected = [
      "| id  | quantity | product                |",
      "| --- | -------: | ---------------------- |",
      "| 1   |        5 | Tourniquet<br>Standard |",
      "| 22  |      100 | Patch                  |",
    ].join("\n")

    assert_equal "#{expected}\n", formatted(records)
  end

  def test_a_pipe_is_escaped_before_a_newline_becomes_br
    expected = [
      "| note      |",
      "| --------- |",
      "| a\\|b<br>c |",
    ].join("\n")

    assert_equal "#{expected}\n", formatted([Drar::CLI::Record{"note" => "a|b\nc"}])
  end
end
