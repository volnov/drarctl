require "minitest/autorun"

require "./dictionary"

# :nodoc:
class DictionaryTest < Minitest::Test
  def test_printer_type_id_reads_the_known_names
    assert_equal 0, Drar::Dictionary.printer_type_id("FDM")
    assert_equal 1, Drar::Dictionary.printer_type_id("SLA")
  end

  def test_printer_type_id_ignores_case
    assert_equal 0, Drar::Dictionary.printer_type_id("fdm")
    assert_equal 1, Drar::Dictionary.printer_type_id("sla")
  end

  def test_printer_type_name_reads_the_known_ids
    assert_equal "FDM", Drar::Dictionary.printer_type_name(0)
    assert_equal "SLA", Drar::Dictionary.printer_type_name(1)
  end

  def test_printer_type_name_reads_a_string_id
    assert_equal "FDM", Drar::Dictionary.printer_type_name("0")
    assert_equal "SLA", Drar::Dictionary.printer_type_name("1")
  end

  def test_an_unknown_printer_type_is_nil
    assert_nil Drar::Dictionary.printer_type_id("resin")
    assert_nil Drar::Dictionary.printer_type_name(9)
    assert_nil Drar::Dictionary.printer_type_name("9")
  end

  def test_filament_size_reads_every_known_id
    assert_equal "3", Drar::Dictionary.filament_size(2)
    assert_equal "1.75", Drar::Dictionary.filament_size(3)
    assert_equal "n/a", Drar::Dictionary.filament_size(4)
    assert_equal "2.85", Drar::Dictionary.filament_size(5)
  end

  def test_filament_size_reads_a_string_id
    assert_equal "1.75", Drar::Dictionary.filament_size("3")
  end

  def test_filament_size_id_reverses_a_known_size
    assert_equal 3, Drar::Dictionary.filament_size_id("1.75")
  end

  def test_an_unknown_filament_size_is_nil
    assert_nil Drar::Dictionary.filament_size(99)
    assert_nil Drar::Dictionary.filament_size_id("2.5")
  end
end
