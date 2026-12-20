require "minitest/autorun"

require "../formatters"

# :nodoc:
class CLITextFormatterTest < Minitest::Test
  def records : Array(Drar::CLI::Record)
    [
      Drar::CLI::Record{"id" => "1", "name" => "Foo", "tags" => ["api", "sms"]},
      Drar::CLI::Record{"id" => "22", "name" => "Bar", "tags" => ["api"]},
    ]
  end

  def formatter : Drar::CLI::TextFormatter
    Drar::CLI::TextFormatter.new(false, Hash(String, String).new)
  end

  def formatted(records : Array(Drar::CLI::Record)) : String
    io = IO::Memory.new
    formatter.list io, records

    io.to_s
  end

  def test_a_list_is_one_line_per_record_with_the_columns_lined_up
    expected = <<-TEXT
      ID  NAME  TAGS
      --  ----  --------
      1   Foo   api, sms
      22  Bar   api
      TEXT

    assert_equal "#{expected}\n", formatted(records)
  end

  def test_a_nil_field_renders_empty
    one = [Drar::CLI::Record{"id" => "5f7b1f", "name" => nil, "house" => "1"}]

    assert_equal "ID      NAME  HOUSE\n------  ----  -----\n5f7b1f        1\n", formatted(one)
  end

  def test_a_list_field_is_joined_with_commas
    one = [Drar::CLI::Record{"tags" => ["api", "sms"]}]
    output = formatted(one)
    assert_equal "TAGS\n--------\napi, sms\n", output
  end

  def test_a_record_missing_a_column_leaves_the_cell_empty
    one = [Drar::CLI::Record{"id" => "1", "name" => "Foo"}]
    two = Drar::CLI::Record{"id" => "22", "house" => "1"}

    expected = <<-TEXT
      ID  NAME  HOUSE
      --  ----  -----
      1   Foo
      22        1
      TEXT
    output = formatted([one.first, two])
    assert_equal "#{expected}\n", output
  end

  def test_numeric_columns_are_right_aligned
    records = [
      Drar::CLI::Record{"id" => "1", "quantity" => "5", "name" => "Foo"},
      Drar::CLI::Record{"id" => "22", "quantity" => "100", "name" => "Bar"},
      Drar::CLI::Record{"id" => "333", "name" => "Baz"},
    ]

    expected = <<-TEXT
      ID   QUANTITY  NAME
      ---  --------  ----
      1           5  Foo
      22        100  Bar
      333            Baz
      TEXT

    assert_equal "#{expected}\n", formatted(records)
  end

  def test_numeric_headers_are_right_aligned_to_a_wider_column
    records = [
      Drar::CLI::Record{"count" => "1234567"},
      Drar::CLI::Record{"count" => "7"},
    ]

    expected = <<-TEXT
        COUNT
      -------
      1234567
            7
      TEXT

    assert_equal "#{expected}\n", formatted(records)
  end

  def test_identifier_tokens_keep_a_numeric_word_left_aligned
    records = [
      Drar::CLI::Record{"count" => "7", "request_count" => "9", "sku_count" => "3", "total" => "12"},
      Drar::CLI::Record{"count" => "1", "request_count" => "20", "sku_count" => "40", "total" => "5"},
    ]

    expected = <<-TEXT
      COUNT  REQUEST_COUNT  SKU_COUNT  TOTAL
      -----  -------------  ---------  -----
          7  9              3             12
          1  20             40             5
      TEXT

    assert_equal "#{expected}\n", formatted(records)
  end

  def test_no_records_says_so
    assert_equal "#{Drar::CLI::TextFormatter::EMPTY}\n", formatted([] of Drar::CLI::Record)
    assert_equal "No records.\n", formatted([] of Drar::CLI::Record)
  end

  def test_a_multiline_cell_keeps_the_columns_aligned
    records = [
      Drar::CLI::Record{"id" => "1", "quantity" => "5", "product" => "Tourniquet\nStandard"},
      Drar::CLI::Record{"id" => "22", "quantity" => "100", "product" => "Patch"},
    ]

    expected = [
      "ID  QUANTITY  PRODUCT",
      "--  --------  ----------",
      "1          5  Tourniquet",
      "              Standard",
      "22       100  Patch",
    ].join("\n")

    assert_equal "#{expected}\n", formatted(records)
  end

  def test_a_multiline_column_is_as_wide_as_its_longest_line
    records = [Drar::CLI::Record{"n" => "AAA\nB"}]

    expected = [
      "N",
      "---",
      "AAA",
      "B",
    ].join("\n")

    assert_equal "#{expected}\n", formatted(records)
  end

  def test_a_continuation_line_leaves_a_column_without_a_line_blank
    records = [Drar::CLI::Record{"product" => "A\nLonger", "quantity" => "7"}]

    expected = [
      "PRODUCT  QUANTITY",
      "-------  --------",
      "A               7",
      "Longer",
    ].join("\n")

    assert_equal "#{expected}\n", formatted(records)
  end

  def test_every_printed_line_is_stripped_of_trailing_whitespace
    records = [
      Drar::CLI::Record{"id" => "1", "product" => "Short\nA longer product"},
      Drar::CLI::Record{"id" => "2", "product" => "Patch"},
    ]
    output = formatted(records)

    output.each_line do |line|
      assert_equal line.rstrip, line.chomp
    end
    assert output.lines.size > 4
  end

  def test_one_record_is_a_key_value_table
    io = IO::Memory.new
    formatter.single io, records.first

    expected = <<-TEXT
      id    1
      name  Foo
      tags  api, sms
      TEXT

    assert_equal "#{expected}\n", io.to_s
  end

  def test_a_single_record_pads_its_names_to_the_longest
    io = IO::Memory.new
    formatter.single io, Drar::CLI::Record{"id" => "1", "created_at" => "now"}

    assert_equal "id          1\ncreated_at  now\n", io.to_s
  end

  def test_a_single_record_with_a_nil_field_renders_empty
    io = IO::Memory.new
    formatter.single io, Drar::CLI::Record{"id" => "1", "name" => nil}

    assert_equal "id    1\nname  \n", io.to_s
  end

  def test_an_empty_single_record_writes_nothing
    io = IO::Memory.new
    formatter.single io, Drar::CLI::Record.new

    assert_empty io.to_s
  end
end
