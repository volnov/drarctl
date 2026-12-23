require "json"
require "minitest/autorun"

require "../../cli"
require "../test_helper"

# :nodoc:
class CLICommandsNotificationsTest < Minitest::Test
  include Drar::CLI::TestHelper

  def no_env : Hash(String, String)
    Hash(String, String).new
  end

  # One entry of the notification list.
  def notification_record : JSON::Any
    JSON.parse(%({"user_notification_id":42,"notification_id":1,"notification_type":"poll","status":"unread","title_uk":"Оновлення","title_en":"Update","snooze_until":null,"created_at":"2026-12-01T10:00:00Z"}))
  end

  # The same notification with no Ukrainian title, so English is all there is.
  def english_only_notification_record : JSON::Any
    JSON.parse(%({"user_notification_id":42,"notification_id":1,"notification_type":"poll","status":"unread","title_uk":"","title_en":"Update","created_at":"2026-12-01T10:00:00Z"}))
  end

  # One entry of the notification list, with only the fields a test varies.
  def notification_entry(
    id : Int32,
    status : String = "unread",
    title_uk : String = "Оновлення",
    title_en : String = "Update",
    selected_options : Array(Int32)? = nil,
  ) : JSON::Any
    record = JSON.parse(%({"user_notification_id":#{id},"notification_id":#{id},"notification_type":"poll","status":"#{status}","title_uk":"#{title_uk}","title_en":"#{title_en}","snooze_until":null,"created_at":"2026-12-01T10:00:00Z"}))
    if selected_options
      record.as_h["response"] = JSON.parse(%({"selected_options":#{selected_options}}))
    end

    record
  end

  # One poll notification behind its own endpoint.
  def poll_user_notification_record : JSON::Any
    JSON.parse(%({"id":42,"notification_id":1,"status":"unread","notification":{"id":1,"type":"poll","title_uk":"Оновлення","title_en":"Update"},"options":[{"id":1,"title":"Yes"},{"id":3,"title":"No"}],"snooze_until":null,"created_at":"2026-12-01T10:00:00Z"}))
  end

  def setting_record(topic : String = "requests") : JSON::Any
    JSON.parse(%({"topic":"#{topic}","email":true,"telegram":false,"in_app":true}))
  end

  def test_list_shows_notifications
    with_server do |server|
      server.notification_records.clear
      server.notification_records << notification_record

      code, output, error = run_cli(["notifications", "list"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 1 of 1 notifications", output.lines.first
      assert_equal %w[ID TYPE STATUS TITLE SNOOZE_UNTIL CREATED_AT], output.lines[1].split(/\s{2,}/)
      assert_includes output, "42"
      assert_includes output, "poll"
      assert_includes output, "unread"
      assert_includes output, "Оновлення"
      assert_includes output, "2026-12-01T10:00:00Z"
      assert_equal "/api/my/notifications", server.calls.last.path
      assert_equal "page=1&per_page=30", server.calls.last.query
    end
  end

  def test_list_falls_back_to_the_english_title
    with_server do |server|
      server.notification_records.clear
      server.notification_records << english_only_notification_record

      code, output, error = run_cli(["notifications", "list", "--format=json"], api_env(server))
      parsed = JSON.parse(output).as_a.first

      assert_equal 0, code
      assert_empty error
      assert_equal "Update", parsed["title"].as_s
    end
  end

  def test_list_asks_for_the_limit
    with_server do |server|
      code, _output, error = run_cli(["notifications", "list", "--limit=5"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "page=1&per_page=5", server.calls.last.query
    end
  end

  def test_list_refuses_the_page_flag
    with_server do |server|
      code, output, error = run_cli(["notifications", "list", "--page=2"], api_env(server))

      assert_equal 2, code, "list should refuse --page"
      assert_empty output
      assert_match /unknown flag --page/, error
      assert_empty server.calls
    end
  end

  def test_list_in_json_has_the_fixed_columns
    with_server do |server|
      server.notification_records.clear
      server.notification_records << notification_record

      code, output, error = run_cli(["notifications", "list", "--format=json"], api_env(server))
      parsed = JSON.parse(output).as_a.first

      assert_equal 0, code
      assert_empty error
      assert_equal %w[id type status title snooze_until created_at], parsed.as_h.keys
      assert_equal "42", parsed["id"].as_s
      assert_equal "poll", parsed["type"].as_s
      assert_equal "unread", parsed["status"].as_s
      assert_equal "Оновлення", parsed["title"].as_s
      assert_nil parsed["snooze_until"].as_s?
      assert_equal "2026-12-01T10:00:00Z", parsed["created_at"].as_s
    end
  end

  def test_list_in_markdown_is_a_table
    with_server do |server|
      server.notification_records.clear
      server.notification_records << notification_record

      code, output, error = run_cli(["notifications", "list", "--format=markdown"], api_env(server))
      headings = output.lines.first.split('|').map(&.strip).reject(&.empty?)

      assert_equal 0, code
      assert_empty error
      assert_equal %w[id type status title snooze_until created_at], headings
      assert_includes output, "Оновлення"
    end
  end

  def test_list_shows_read_and_responded_notifications_too
    with_server do |server|
      server.notification_records.clear
      server.notification_records << notification_entry(42, title_uk: "No response", title_en: "No response")
      server.notification_records << notification_entry(43, title_uk: "Selected", title_en: "Selected", selected_options: [1])
      server.notification_records << notification_entry(44, status: "read", title_uk: "Already read", title_en: "Already read")

      code, output, error = run_cli(["notifications", "list"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 3 of 3 notifications", output.lines.first
      assert_includes output, "No response"
      assert_includes output, "Selected"
      assert_includes output, "Already read"

      code, output, error = run_cli(["notifications", "list", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_empty error
      parsed = JSON.parse(output).as_a
      assert_equal ["No response", "Selected", "Already read"], parsed.map(&.["title"].as_s)
      assert_equal "/api/my/notifications", server.calls.last.path
      assert_equal "page=1&per_page=30", server.calls.last.query
    end
  end

  def test_list_unread_reads_the_active_endpoint
    with_server do |server|
      server.notification_records.clear
      server.notification_records << notification_entry(42, title_uk: "No response", title_en: "No response")
      server.notification_records << notification_entry(43, title_uk: "Selected", title_en: "Selected", selected_options: [1])
      server.notification_records << notification_entry(44, status: "read", title_uk: "Already read", title_en: "Already read")

      code, output, error = run_cli(["notifications", "list", "--unread"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 2 of 2 notifications", output.lines.first
      assert_includes output, "No response"
      assert_includes output, "Selected"
      refute_includes output, "Already read"
      assert_equal "/api/my/notifications/active", server.calls.last.path
      assert_equal "page=1&per_page=30", server.calls.last.query
    end
  end

  def test_list_unread_asks_for_the_limit
    with_server do |server|
      code, _output, error = run_cli(["notifications", "list", "--unread", "--limit=5"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "/api/my/notifications/active", server.calls.last.path
      assert_equal "page=1&per_page=5", server.calls.last.query
    end
  end

  def test_list_unread_true_reads_the_active_endpoint
    with_server do |server|
      code, _output, error = run_cli(["notifications", "list", "--unread=true"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "/api/my/notifications/active", server.calls.last.path
    end
  end

  def test_list_unread_false_reads_the_inbox_endpoint
    with_server do |server|
      code, _output, error = run_cli(["notifications", "list", "--unread=false"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "/api/my/notifications", server.calls.last.path
    end
  end

  def test_list_rejects_a_non_boolean_unread_value_before_the_api_call
    with_server do |server|
      code, output, error = run_cli(["notifications", "list", "--unread=maybe"], api_env(server))

      assert_equal 2, code
      assert_empty output
      assert_includes error, "--unread must be true or false"
      assert_empty server.calls
    end
  end

  def test_list_unread_reads_the_second_page_from_the_active_endpoint
    with_server do |server|
      server.notification_records.clear
      (1..101).each { |id| server.notification_records << notification_entry(id) }

      code, output, error = run_cli(
        ["notifications", "list", "--unread", "--limit=101", "--format=json"],
        api_env(server),
      )

      assert_equal 0, code
      assert_empty error
      parsed = JSON.parse(output).as_a
      assert_equal (1..101).to_a, parsed.map(&.["id"].as_s.to_i)

      active_calls = server.calls.select { |call| call.path == "/api/my/notifications/active" }
      assert_equal 2, active_calls.size
      assert_equal ["page=1&per_page=100", "page=2&per_page=100"], active_calls.map(&.query)
    end
  end

  def test_list_unread_in_json_has_the_fixed_columns
    with_server do |server|
      server.notification_records.clear
      server.notification_records << notification_entry(42)

      code, output, error = run_cli(["notifications", "list", "--unread", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_empty error
      parsed = JSON.parse(output).as_a.first
      assert_equal %w[id type status title snooze_until created_at], parsed.as_h.keys
      assert_equal "42", parsed["id"].as_s
      assert_equal "poll", parsed["type"].as_s
      assert_equal "unread", parsed["status"].as_s
      assert_equal "Оновлення", parsed["title"].as_s
      assert_nil parsed["snooze_until"].as_s?
      assert_equal "2026-12-01T10:00:00Z", parsed["created_at"].as_s
      assert_equal "/api/my/notifications/active", server.calls.last.path
    end
  end

  def test_list_unread_falls_back_to_the_english_title
    with_server do |server|
      server.notification_records.clear
      server.notification_records << notification_entry(42, title_uk: "", title_en: "Update")

      code, output, error = run_cli(["notifications", "list", "--unread", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_empty error
      parsed = JSON.parse(output).as_a.first
      assert_equal "Update", parsed["title"].as_s
    end
  end

  def test_list_unread_with_nothing_active_is_empty
    with_server do |server|
      server.notification_records.clear
      server.notification_records << notification_entry(44, status: "read", title_en: "Already read")

      code, output, error = run_cli(["notifications", "list", "--unread", "--format=json"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_empty JSON.parse(output).as_a

      code, output, error = run_cli(["notifications", "list", "--unread"], api_env(server))

      assert_equal 0, code
      assert_empty error
      assert_equal "Showing 0 of 0 notifications", output.lines.first
      assert_includes output, "No records."
      assert_equal "/api/my/notifications/active", server.calls.last.path
    end
  end

  def test_list_unread_refuses_the_page_flag
    with_server do |server|
      code, output, error = run_cli(["notifications", "list", "--unread", "--page=2"], api_env(server))

      assert_equal 2, code, "unread list should refuse --page"
      assert_empty output
      assert_match /unknown flag --page/, error
      assert_empty server.calls
    end
  end

  def test_list_unread_without_credentials_exits_four
    with_server do |server|
      code, output, error = run_cli(["notifications", "list", "--unread"], signed_out_env(server))

      assert_equal 4, code
      assert_empty output
      assert_match "not signed in", error
    end
  end

  def test_list_unread_with_a_refused_token_exits_four
    with_server do |server|
      code, output, error = run_cli(["notifications", "list", "--unread"], api_env(server, "not-the-token"))

      assert_equal 4, code
      assert_empty output
      assert_match "refused the credentials", error
    end
  end

  # One field per line, keyed by the record field, with the value it printed.
  private def rows_of(output : String) : Hash(String, String)
    rows = {} of String => String
    output.each_line do |line|
      next if line.empty?

      parts = line.strip.split(/\s+/, 2)
      rows[parts[0]] = parts[1]? || ""
    end
    rows
  end

  def test_get_prints_one_user_notification
    with_server do |server|
      server.user_notification_records.clear
      server.user_notification_records << poll_user_notification_record

      code, output, error = run_cli(["notifications", "get", "42", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert_equal %w[id type status title options snooze_until created_at], parsed.as_h.keys
      assert_equal "42", parsed["id"].as_s
      assert_equal "poll", parsed["type"].as_s
      assert_equal "unread", parsed["status"].as_s
      assert_equal "Оновлення", parsed["title"].as_s
      assert_equal ["Yes", "No"], parsed["options"].as_a.map(&.as_s)
      assert_nil parsed["snooze_until"].raw
      assert_equal "2026-12-01T10:00:00Z", parsed["created_at"].as_s
      assert_equal "/api/my/user_notifications/42", server.calls.last.path
    end
  end

  def test_get_in_text_shows_every_field
    with_server do |server|
      server.user_notification_records.clear
      server.user_notification_records << poll_user_notification_record

      code, output, error = run_cli(["notifications", "get", "42"], api_env(server))

      assert_equal 0, code
      assert_empty error
      rows = rows_of(output)
      assert_equal %w[id type status title options snooze_until created_at], rows.keys
      assert_equal "42", rows["id"]
      assert_equal "poll", rows["type"]
      assert_equal "unread", rows["status"]
      assert_equal "Оновлення", rows["title"]
      assert_equal "Yes, No", rows["options"]
      assert_equal "", rows["snooze_until"]
      refute_includes output, "{\""
      refute_includes output, "[\""
    end
  end

  def test_get_falls_back_to_the_english_title
    with_server do |server|
      server.user_notification_records.clear
      server.user_notification_records << JSON.parse(%({"id":42,"status":"unread","notification":{"type":"poll","title_uk":"","title_en":"Update"},"options":[],"created_at":"2026-12-01T10:00:00Z"}))

      code, output, error = run_cli(["notifications", "get", "42", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert_equal "Update", parsed["title"]?.try(&.as_s)
      assert_equal "poll", parsed["type"]?.try(&.as_s)
    end
  end

  def test_get_renders_a_record_with_only_an_id
    with_server do |server|
      server.user_notification_records.clear
      server.user_notification_records << JSON.parse(%({"id": 43}))

      code, output, error = run_cli(["notifications", "get", "43"], api_env(server))

      assert_equal 0, code
      assert_empty error
      rows = rows_of(output)
      assert_equal %w[id type status title options snooze_until created_at], rows.keys
      assert_equal "43", rows["id"]
      %w[type status title options snooze_until created_at].each do |field|
        assert_equal "", rows[field], field
      end

      code, output, error = run_cli(["notifications", "get", "43", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert_equal %w[id type status title options snooze_until created_at], parsed.as_h.keys
      assert_equal "43", parsed["id"].as_s
      %w[type status title snooze_until created_at].each do |field|
        assert_nil parsed[field].raw, field
      end
      assert parsed["options"].raw.nil? || parsed["options"].as_a.empty?
    end
  end

  def test_get_needs_one_argument
    code, output, error = run_cli(["notifications", "get"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match "notifications get needs one argument", error
  end

  def test_get_takes_one_argument
    code, output, error = run_cli(["notifications", "get", "1", "2"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match "notifications get takes one argument", error
  end

  def test_get_of_an_unknown_notification_is_a_failure
    with_server do |server|
      server.user_notification_records.clear
      server.user_notification_records << poll_user_notification_record

      code, output, error = run_cli(["notifications", "get", "999"], api_env(server))

      assert_equal 1, code
      assert_empty output
      assert_match "unknown record", error
    end
  end

  def test_read_marks_a_notification_read
    with_server do |server|
      server.user_notification_records.clear
      server.user_notification_records << poll_user_notification_record

      code, output, error = run_cli(["notifications", "read", "42"], api_env(server))
      lines = output.lines

      assert_equal 0, code
      assert_empty error
      assert_equal 2, lines.size
      assert_equal ["id", "42"], lines[0].split(/\s+/, 2)
      assert_equal ["status", "read"], lines[1].split(/\s+/, 2)
      refute_includes output, "user_notification_id"

      call = server.calls.last
      assert_equal "PATCH", call.method
      assert_equal "/api/my/user_notifications/42", call.path
      assert_equal %({"status":"read"}), call.body
    end
  end

  def test_read_in_json_is_the_status_record
    with_server do |server|
      server.user_notification_records.clear
      server.user_notification_records << poll_user_notification_record

      code, output, error = run_cli(["notifications", "read", "42", "--format=json"], api_env(server))
      parsed = JSON.parse(output)

      assert_equal 0, code
      assert_empty error
      assert_equal %w[id status], parsed.as_h.keys
      assert_equal "42", parsed["id"].to_s
      assert_equal "read", parsed["status"].as_s
      refute parsed.as_h.has_key?("user_notification_id")
    end
  end

  def test_read_takes_one_argument
    code, output, error = run_cli(["notifications", "read", "1", "2"], no_env)

    assert_equal 2, code
    assert_empty output
    assert_match "notifications read takes one argument", error
  end

  def test_list_without_credentials_exits_four
    with_server do |server|
      code, output, error = run_cli(["notifications", "list"], signed_out_env(server))

      assert_equal 4, code
      assert_empty output
      assert_match "not signed in", error
    end
  end

  def test_list_with_a_refused_token_exits_four
    with_server do |server|
      code, output, error = run_cli(["notifications", "list"], api_env(server, "not-the-token"))

      assert_equal 4, code
      assert_empty output
      assert_match "refused the credentials", error
      assert_includes error, server.api_url
    end
  end

  def test_get_refuses_an_id_that_is_not_a_number
    with_server do |server|
      code, output, error = run_cli(["notifications", "get", "abc"], api_env(server))

      assert_equal 2, code
      assert_empty output
      assert_match /positive number/, error
      assert_empty server.calls
    end
  end

  def test_read_refuses_a_non_positive_id
    with_server do |server|
      code, output, error = run_cli(["notifications", "read", "0"], api_env(server))

      assert_equal 2, code
      assert_empty output
      assert_match /positive number/, error
      assert_empty server.calls
    end
  end

  def test_help_lists_the_notifications_resource_and_actions
    code, output, error = run_cli(["notifications", "--help"], no_env)

    assert_equal 0, code
    assert_empty error
    %w[list get read].each do |action|
      assert_match /^\s+#{action}:/m, output
    end
    %w[active settings setting respond].each do |action|
      refute_match /^\s+#{action}:/m, output
    end
  end

  def test_program_help_lists_the_notifications_resource
    code, output, error = run_cli(["--help"], no_env)

    assert_equal 0, code
    assert_empty error
    assert_match /^\s+notifications:/m, output
  end

  def test_action_help_documents_the_flags
    code, output, error = run_cli(["notifications", "list", "--help"], no_env)
    assert_equal 0, code
    assert_empty error
    assert_includes output, "--limit=N"
    unread_line = output.lines.find(&.includes?("--unread"))
    assert unread_line, "the help does not list --unread"
    assert_includes unread_line.not_nil!, "--unread [=BOOL]"
    refute_includes output, "--page"
  end
end
