require "minitest/autorun"

require "../formatters"

# :nodoc:
class CLITextFormatterColorTest < Minitest::Test
  RESET  = "\e[0m"
  BOLD   = "\e[1m"
  UNDER  = "\e[4m"
  KEY    = "\e[1;34m"
  ACCENT = "\e[1;36m"
  TIME   = "\e[2m"
  BOOL   = "\e[33m"

  def formatter(mode : String = "auto", env : Hash(String, String) = Hash(String, String).new) : Drar::CLI::TextFormatter
    Drar::CLI::TextFormatter.new(mode, env)
  end

  def list_records : Array(Drar::CLI::Record)
    [
      Drar::CLI::Record{
        "id"         => "1",
        "type"       => "print",
        "state"      => "confirmed",
        "quantity"   => "10",
        "product"    => "Tourniquet",
        "created_at" => "2026-11-30T10:00:00Z",
      },
      Drar::CLI::Record{
        "id"         => "2",
        "type"       => "print",
        "state"      => "reserved",
        "quantity"   => "5",
        "product"    => "Patch",
        "created_at" => "2026-11-30T11:00:00Z",
      },
    ]
  end

  def list_output(
    records : Array(Drar::CLI::Record) = list_records,
    mode : String = "always",
    env : Hash(String, String) = Hash(String, String).new,
  ) : String
    io = IO::Memory.new
    formatter(mode, env).list io, records

    io.to_s
  end

  def single_line(key : String, value : String, width : Int32 = 13) : String
    "#{KEY}#{key}#{RESET}#{" " * (width - key.size + 2)}#{value}"
  end

  def test_auto_is_plain_when_the_output_is_not_a_terminal
    refute formatter("auto").color?(IO::Memory.new)
  end

  def test_auto_honors_no_color
    refute formatter("auto", {"NO_COLOR" => "1"}).color?(IO::Memory.new)
    refute formatter("auto", {"NO_COLOR" => "1", "CLICOLOR_FORCE" => "1"}).color?(IO::Memory.new)
    assert formatter("auto", {"NO_COLOR" => "", "CLICOLOR_FORCE" => "1"}).color?(IO::Memory.new)
  end

  def test_auto_honors_clicolor_force
    assert formatter("auto", {"CLICOLOR_FORCE" => "1"}).color?(IO::Memory.new)
    assert formatter("auto", {"CLICOLOR_FORCE" => "yes"}).color?(IO::Memory.new)
    assert formatter("auto", {"CLICOLOR_FORCE" => "1", "CLICOLOR" => "0"}).color?(IO::Memory.new)
    refute formatter("auto", {"CLICOLOR_FORCE" => "0"}).color?(IO::Memory.new)
    refute formatter("auto", {"CLICOLOR_FORCE" => ""}).color?(IO::Memory.new)
  end

  def test_auto_honors_clicolor_zero
    refute formatter("auto", {"CLICOLOR" => "0"}).color?(IO::Memory.new)
  end

  def test_always_forces_color_even_when_the_output_is_not_a_terminal
    assert formatter("always").color?(IO::Memory.new)
    assert formatter("always", {"NO_COLOR" => "1", "CLICOLOR" => "0"}).color?(IO::Memory.new)
  end

  def test_never_forces_plain_even_when_color_would_be_forced
    refute formatter("never").color?(IO::Memory.new)
    refute formatter("never", {"CLICOLOR_FORCE" => "1"}).color?(IO::Memory.new)
  end

  def test_boolean_initializer_maps_to_auto_and_always
    assert_equal "always", Drar::CLI::TextFormatter.new(true, Hash(String, String).new).color_mode
    assert_equal "auto", Drar::CLI::TextFormatter.new(false, Hash(String, String).new).color_mode
    assert Drar::CLI::TextFormatter.new(true, Hash(String, String).new).color?(IO::Memory.new)
    refute Drar::CLI::TextFormatter.new(false, Hash(String, String).new).color?(IO::Memory.new)
  end

  def test_visible_size_and_padding_ignore_ansi_sequences
    text_formatter = formatter("always")

    assert_equal 4, text_formatter.visible_size("#{ACCENT}1234#{RESET}")
    assert_equal "#{ACCENT}1234#{RESET} ", text_formatter.ljust_visible("#{ACCENT}1234#{RESET}", 5)
  end

  def test_auto_with_clicolor_force_styles_a_list
    output = list_output(mode: "auto", env: {"CLICOLOR_FORCE" => "1"})

    assert_includes output, "#{BOLD}#{UNDER}ID#{RESET}"
    assert_includes output, "#{ACCENT}1#{RESET}"
    assert_includes output, "#{TIME}2026-11-30T10:00:00Z#{RESET}"
  end

  def test_auto_without_a_terminal_keeps_a_list_plain
    output = list_output(mode: "auto")

    refute_includes output, "\e["
    assert_includes output, "ID  TYPE   STATE      QUANTITY  PRODUCT"
  end

  def test_a_styled_list_uses_ansi_headers_and_semantic_cells
    expected = [
      "#{BOLD}#{UNDER}ID#{RESET}  #{BOLD}#{UNDER}TYPE#{RESET}   #{BOLD}#{UNDER}STATE#{RESET}      #{BOLD}#{UNDER}QUANTITY#{RESET}  #{BOLD}#{UNDER}PRODUCT#{RESET}     #{BOLD}#{UNDER}CREATED_AT#{RESET}",
      "--  -----  ---------  --------  ----------  --------------------",
      "#{ACCENT}1#{RESET}   print  confirmed        10  #{ACCENT}Tourniquet#{RESET}  #{TIME}2026-11-30T10:00:00Z#{RESET}",
      "#{ACCENT}2#{RESET}   print  reserved          5  #{ACCENT}Patch#{RESET}       #{TIME}2026-11-30T11:00:00Z#{RESET}",
    ].join("\n") + "\n"

    assert_equal expected, list_output
  end

  def test_a_styled_list_styles_booleans_and_rfc3339_values
    records = [
      Drar::CLI::Record{
        "id"       => "1",
        "enabled"  => "true",
        "archived" => "false",
        "reported" => "2026-11-30T10:00:00Z",
        "label"    => "still-true",
      },
    ]
    expected = [
      "#{BOLD}#{UNDER}ID#{RESET}  #{BOLD}#{UNDER}ENABLED#{RESET}  #{BOLD}#{UNDER}ARCHIVED#{RESET}  #{BOLD}#{UNDER}REPORTED#{RESET}              #{BOLD}#{UNDER}LABEL#{RESET}",
      "--  -------  --------  --------------------  ----------",
      "#{ACCENT}1#{RESET}   #{BOOL}true#{RESET}     #{BOOL}false#{RESET}     #{TIME}2026-11-30T10:00:00Z#{RESET}  still-true",
    ].join("\n") + "\n"

    assert_equal expected, list_output(records)
  end

  def test_a_styled_single_record_styles_ids_dates_and_leaves_other_values_plain
    record = Drar::CLI::Record{
      "id"            => "1",
      "connection_id" => "2",
      "user_id"       => "3",
      "client_id"     => "client-4",
      "branch"        => "main",
      "number"        => "42",
      "created_at"    => "2026-11-30T10:00:00Z",
      "updated_at"    => "2026-11-30T11:00:00Z",
      "expires_at"    => "2026-11-30T12:00:00Z",
      "date"          => "2026-11-30",
      "time"          => "12:00",
      "updated"       => "yesterday",
      "created"       => "today",
      "scope"         => "user read:requests",
      "quantity"      => "10",
    }
    io = IO::Memory.new
    formatter("always").single io, record

    expected = [
      single_line("id", "#{ACCENT}1#{RESET}"),
      single_line("connection_id", "#{ACCENT}2#{RESET}"),
      single_line("user_id", "#{ACCENT}3#{RESET}"),
      single_line("client_id", "#{ACCENT}client-4#{RESET}"),
      single_line("branch", "#{ACCENT}main#{RESET}"),
      single_line("number", "#{ACCENT}42#{RESET}"),
      single_line("created_at", "#{TIME}2026-11-30T10:00:00Z#{RESET}"),
      single_line("updated_at", "#{TIME}2026-11-30T11:00:00Z#{RESET}"),
      single_line("expires_at", "#{TIME}2026-11-30T12:00:00Z#{RESET}"),
      single_line("date", "#{TIME}2026-11-30#{RESET}"),
      single_line("time", "#{TIME}12:00#{RESET}"),
      single_line("updated", "#{TIME}yesterday#{RESET}"),
      single_line("created", "#{TIME}today#{RESET}"),
      single_line("scope", "user read:requests"),
      single_line("quantity", "10"),
    ].join("\n") + "\n"

    assert_equal expected, io.to_s
  end

  def test_names_that_only_contain_heuristic_words_stay_plain
    record = Drar::CLI::Record{
      "timeout"    => "30",
      "updated_by" => "alice",
      "grid"       => "A1",
      "id"         => "1",
    }
    io = IO::Memory.new
    formatter("always").single io, record

    expected = [
      single_line("timeout", "30", 10),
      single_line("updated_by", "alice", 10),
      single_line("grid", "A1", 10),
      single_line("id", "#{ACCENT}1#{RESET}", 10),
    ].join("\n") + "\n"

    assert_equal expected, io.to_s
  end

  def test_a_styled_single_record_styles_reference_identifier_fields
    record = Drar::CLI::Record{
      "request"                => "1",
      "fulfillment_request"    => "2",
      "fulfillment_request_id" => "3",
      "printer"                => "4",
      "printer_model"          => "5",
      "printer_manufacturer"   => "6",
      "manufacturer"           => "7",
      "model"                  => "8",
      "product"                => "9",
      "request_product"        => "10",
      "ttn"                    => "20450000000000",
      "sku"                    => "SKU-1",
      "slug"                   => "standard",
      "branch"                 => "main",
      "branches"               => "main,dev",
      "connection_id"          => "11",
      "user_id"                => "12",
      "product_print_weight"   => "13",
      "model_height"           => "14",
      "printer_type"           => "FDM",
      "product_name"           => "Tourniquet",
    }
    io = IO::Memory.new
    formatter("always").single io, record

    expected = [
      single_line("request", "#{ACCENT}1#{RESET}", 22),
      single_line("fulfillment_request", "#{ACCENT}2#{RESET}", 22),
      single_line("fulfillment_request_id", "#{ACCENT}3#{RESET}", 22),
      single_line("printer", "#{ACCENT}4#{RESET}", 22),
      single_line("printer_model", "#{ACCENT}5#{RESET}", 22),
      single_line("printer_manufacturer", "#{ACCENT}6#{RESET}", 22),
      single_line("manufacturer", "#{ACCENT}7#{RESET}", 22),
      single_line("model", "#{ACCENT}8#{RESET}", 22),
      single_line("product", "#{ACCENT}9#{RESET}", 22),
      single_line("request_product", "#{ACCENT}10#{RESET}", 22),
      single_line("ttn", "#{ACCENT}20450000000000#{RESET}", 22),
      single_line("sku", "#{ACCENT}SKU-1#{RESET}", 22),
      single_line("slug", "#{ACCENT}standard#{RESET}", 22),
      single_line("branch", "#{ACCENT}main#{RESET}", 22),
      single_line("branches", "#{ACCENT}main,dev#{RESET}", 22),
      single_line("connection_id", "#{ACCENT}11#{RESET}", 22),
      single_line("user_id", "#{ACCENT}12#{RESET}", 22),
      single_line("product_print_weight", "13", 22),
      single_line("model_height", "14", 22),
      single_line("printer_type", "FDM", 22),
      single_line("product_name", "Tourniquet", 22),
    ].join("\n") + "\n"

    assert_equal expected, io.to_s
  end

  def test_a_styled_list_styles_reference_identifier_columns
    reference_fields = {
      "request"                => "request-value",
      "fulfillment_request"    => "fulfillment-request-value",
      "fulfillment_request_id" => "fulfillment-request-id-value",
      "printer"                => "printer-value",
      "printer_model"          => "printer-model-value",
      "printer_manufacturer"   => "printer-manufacturer-value",
      "manufacturer"           => "manufacturer-value",
      "model"                  => "model-value",
      "product"                => "product-value",
      "request_product"        => "request-product-value",
      "ttn"                    => "ttn-value",
      "sku"                    => "sku-value",
      "slug"                   => "slug-value",
      "branch"                 => "branch-value",
      "branches"               => "branches-value",
      "connection_id"          => "connection-id-value",
      "user_id"                => "user-id-value",
    }
    plain_fields = {
      "product_print_weight" => "plain-product-weight",
      "model_height"         => "plain-model-height",
      "printer_type"         => "plain-printer-type",
      "product_name"         => "plain-product-name",
    }
    record = Drar::CLI::Record.new
    reference_fields.each { |name, value| record[name] = value }
    plain_fields.each { |name, value| record[name] = value }

    output = list_output([record])

    reference_fields.each do |name, value|
      assert_includes output, "#{ACCENT}#{value}#{RESET}", name
    end
    plain_fields.each do |name, value|
      assert_includes output, value, name
      refute_includes output, "#{ACCENT}#{value}#{RESET}", name
    end
  end

  def test_a_styled_single_record_leaves_non_terminal_identifier_tokens_plain
    record = Drar::CLI::Record{
      "fulfillment_request_comment" => "Looks good",
      "ttn_status"                  => "untracked",
      "product_name"                => "Tourniquet",
      "request"                     => "1",
    }
    io = IO::Memory.new
    formatter("always").single io, record

    expected = [
      single_line("fulfillment_request_comment", "Looks good", 27),
      single_line("ttn_status", "untracked", 27),
      single_line("product_name", "Tourniquet", 27),
      single_line("request", "#{ACCENT}1#{RESET}", 27),
    ].join("\n") + "\n"

    assert_equal expected, io.to_s
  end

  def test_a_styled_single_record_styles_a_plural_ids_identifier
    record = Drar::CLI::Record{
      "filament_type_ids" => "1,2",
      "request"           => "3",
      "printer_model"     => "4",
      "product"           => "Tourniquet",
      "branch"            => "main",
    }
    io = IO::Memory.new
    formatter("always").single io, record

    expected = [
      single_line("filament_type_ids", "#{ACCENT}1,2#{RESET}", 17),
      single_line("request", "#{ACCENT}3#{RESET}", 17),
      single_line("printer_model", "#{ACCENT}4#{RESET}", 17),
      single_line("product", "#{ACCENT}Tourniquet#{RESET}", 17),
      single_line("branch", "#{ACCENT}main#{RESET}", 17),
    ].join("\n") + "\n"

    assert_equal expected, io.to_s
  end

  def test_a_styled_single_record_styles_booleans_and_rfc3339_values
    record = Drar::CLI::Record{
      "id"       => "1",
      "enabled"  => "true",
      "archived" => "false",
      "reported" => "2026-11-30T10:00:00Z",
      "when"     => "2026-11-30 10:00",
      "note"     => "2026-11-30",
      "flag"     => "TRUE",
      "scope"    => "user read:requests",
    }
    io = IO::Memory.new
    formatter("always").single io, record

    expected = [
      single_line("id", "#{ACCENT}1#{RESET}", 8),
      single_line("enabled", "#{BOOL}true#{RESET}", 8),
      single_line("archived", "#{BOOL}false#{RESET}", 8),
      single_line("reported", "#{TIME}2026-11-30T10:00:00Z#{RESET}", 8),
      single_line("when", "#{TIME}2026-11-30 10:00#{RESET}", 8),
      single_line("note", "2026-11-30", 8),
      single_line("flag", "TRUE", 8),
      single_line("scope", "user read:requests", 8),
    ].join("\n") + "\n"

    assert_equal expected, io.to_s
  end

  def test_an_empty_single_value_is_left_unstyled
    io = IO::Memory.new
    formatter("always").single io, Drar::CLI::Record{"id" => nil, "created_at" => nil}

    expected = [
      single_line("id", "", 10),
      single_line("created_at", "", 10),
    ].join("\n") + "\n"

    assert_equal expected, io.to_s
  end

  def test_a_multiline_cell_styles_each_line_independently
    record = Drar::CLI::Record{
      "id"         => "1",
      "created_at" => "2026-11-30T10:00:00Z\n2026-11-30T11:00:00Z",
    }
    io = IO::Memory.new
    formatter("always").list io, [record]

    expected = [
      "#{BOLD}#{UNDER}ID#{RESET}  #{BOLD}#{UNDER}CREATED_AT#{RESET}",
      "--  --------------------",
      "#{ACCENT}1#{RESET}   #{TIME}2026-11-30T10:00:00Z#{RESET}",
      "    #{TIME}2026-11-30T11:00:00Z#{RESET}",
    ].join("\n") + "\n"

    assert_equal expected, io.to_s
  end

  def test_no_records_stays_plain_in_color_mode
    assert_equal "No records.\n", list_output([] of Drar::CLI::Record)
  end
end
