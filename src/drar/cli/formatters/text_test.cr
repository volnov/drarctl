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
      1   Foo   api, sms
      22  Bar   api
      TEXT

    assert_equal "#{expected}\n", formatted(records)
  end

  def test_a_nil_field_renders_empty
    one = [Drar::CLI::Record{"id" => "5f7b1f", "name" => nil, "house" => "1"}]

    assert_equal "ID      NAME  HOUSE\n5f7b1f        1\n", formatted(one)
  end

  def test_a_list_field_is_joined_with_commas
    one = [Drar::CLI::Record{"tags" => ["api", "sms"]}]
    output = formatted(one)
    assert_equal "TAGS\napi, sms\n", output
  end

  def test_a_record_missing_a_column_leaves_the_cell_empty
    one = [Drar::CLI::Record{"id" => "1", "name" => "Foo"}]
    two = Drar::CLI::Record{"id" => "22", "house" => "1"}

    expected = <<-TEXT
      ID  NAME  HOUSE
      1   Foo
      22        1
      TEXT
    output = formatted([one.first, two])
    assert_equal "#{expected}\n", output
  end

  def test_no_records_says_so
    assert_equal "#{Drar::CLI::TextFormatter::EMPTY}\n", formatted([] of Drar::CLI::Record)
    assert_equal "No records.\n", formatted([] of Drar::CLI::Record)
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
