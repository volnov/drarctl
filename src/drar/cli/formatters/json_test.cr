require "json"
require "minitest/autorun"

require "../formatters"

# :nodoc:
class CLIJSONFormatterTest < Minitest::Test
  def record : Drar::CLI::Record
    Drar::CLI::Record{"id" => "fake-1", "tags" => ["api", "sms"], "name" => nil}
  end

  def formatted(records : Array(Drar::CLI::Record)) : String
    io = IO::Memory.new
    Drar::CLI::JSONFormatter.new.list io, records

    io.to_s
  end

  def test_a_list_is_an_array_under_the_api_field_names
    expected = <<-JSON
      [
        {
          "id": "fake-1",
          "tags": [
            "api",
            "sms"
          ],
          "name": null
        }
      ]
      JSON

    assert_equal "#{expected}\n", formatted([record])
  end

  def test_no_records_are_an_empty_array
    assert_equal "[]\n", formatted([] of Drar::CLI::Record)
  end

  def test_one_record_is_an_object
    io = IO::Memory.new
    Drar::CLI::JSONFormatter.new.single io, Drar::CLI::Record{"id" => "fake-1"}

    expected = <<-JSON
      {
        "id": "fake-1"
      }
      JSON

    assert_equal "#{expected}\n", io.to_s
  end

  def test_the_output_parses_back
    parsed = JSON.parse(formatted([record]))

    assert_equal "fake-1", parsed[0]["id"]
    assert_equal ["api", "sms"], parsed[0]["tags"].as_a.map(&.as_s)
    assert_nil parsed[0]["name"].as_s?
  end

  def test_the_fields_keep_the_order_the_record_gave_them
    output = formatted([Drar::CLI::Record{"z" => "last", "a" => "first"}])

    assert output.index(%("z")).not_nil! < output.index(%("a")).not_nil!
  end

  def test_an_empty_single_record_is_an_empty_object
    io = IO::Memory.new
    Drar::CLI::JSONFormatter.new.single io, Drar::CLI::Record.new

    assert_equal "{}\n", io.to_s
  end

  def test_a_newline_in_a_cell_stays_escaped_in_the_string
    output = formatted([Drar::CLI::Record{"product" => "Tourniquet\nMEGA"}])

    expected = <<-'JSON'
      [
        {
          "product": "Tourniquet\nMEGA"
        }
      ]
      JSON

    assert_equal "#{expected}\n", output
    assert_equal "Tourniquet\nMEGA", JSON.parse(output)[0]["product"].as_s
  end
end
