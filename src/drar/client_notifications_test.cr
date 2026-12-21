require "json"
require "minitest/autorun"

require "../drar"
require "./fake"

# :nodoc:
class ClientNotificationsTest < Minitest::Test
  NOTIFICATIONS_PATH         = "/api/my/notifications"
  ACTIVE_NOTIFICATIONS_PATH  = "/api/my/notifications/active"
  USER_NOTIFICATIONS_PATH    = "/api/my/user_notifications"
  NOTIFICATION_SETTINGS_PATH = "/api/my/settings/notifications"

  # One entry of the notification list, as the API sends it.
  def notification_record : JSON::Any
    JSON.parse(%({"user_notification_id":42,"notification_id":1,"notification_type":"poll","status":"unread","title_uk":"Оновлення","title_en":"Update","snooze_until":null,"created_at":"2026-12-01T10:00:00Z"}))
  end

  # The same notification behind its own endpoint, which addresses it by id.
  def notification_detail_record : JSON::Any
    JSON.parse(%({"id":42,"notification_id":1,"notification_type":"poll","status":"unread","title_uk":"Оновлення","title_en":"Update","created_at":"2026-12-01T10:00:00Z"}))
  end

  # One user notification: a poll with options and a nested notification.
  def poll_user_notification_record : JSON::Any
    JSON.parse(%({"id":42,"notification_id":1,"status":"unread","notification":{"id":1,"type":"poll","title_uk":"Оновлення","title_en":"Update"},"options":[{"id":1,"title":"Yes"},{"id":3,"title":"No"}],"snooze_until":null,"created_at":"2026-12-01T10:00:00Z"}))
  end

  def setting_record(topic : String = "requests") : JSON::Any
    JSON.parse(%({"topic":"#{topic}","email":true,"telegram":false,"in_app":true}))
  end

  def test_notifications_reads_one_page
    Drar::Fake::Server.run do |server|
      server.notification_records.clear
      server.notification_records << notification_record

      page = server.client.notifications

      assert_equal 1, page.page
      assert_equal 1, page.records.size
      assert_equal 1, page.total_count
      assert_equal 1, page.total_pages
      assert_equal 42, page.records.first["user_notification_id"].as_i
      assert_equal NOTIFICATIONS_PATH, server.calls.last.path
      assert_equal "page=1&per_page=30", server.calls.last.query
    end
  end

  def test_notifications_sends_the_page_and_per_page
    Drar::Fake::Server.run do |server|
      page = server.client.notifications(page: 2, per_page: 5)

      assert_equal 2, page.page
      assert_equal "page=2&per_page=5", server.calls.last.query
    end
  end

  def test_active_notifications_reads_the_active_endpoint
    Drar::Fake::Server.run do |server|
      page = server.client.active_notifications

      assert_equal 1, page.page
      assert_equal ACTIVE_NOTIFICATIONS_PATH, server.calls.last.path
      assert_equal "page=1&per_page=30", server.calls.last.query
    end
  end

  def test_notification_reads_one_record
    Drar::Fake::Server.run do |server|
      server.notification_records.clear
      server.notification_records << notification_detail_record

      record = server.client.notification(42)

      assert_equal 42, record["id"].as_i
      assert_equal "unread", record["status"].as_s
      assert_equal "#{NOTIFICATIONS_PATH}/42", server.calls.last.path
    end
  end

  def test_user_notification_reads_one_record
    Drar::Fake::Server.run do |server|
      server.user_notification_records.clear
      server.user_notification_records << poll_user_notification_record

      record = server.client.user_notification(42)

      assert_equal 42, record["id"].as_i
      assert_equal "poll", record["notification"]["type"].as_s
      assert_equal "#{USER_NOTIFICATIONS_PATH}/42", server.calls.last.path
    end
  end

  def test_read_user_notification_patches_the_status
    Drar::Fake::Server.run do |server|
      server.user_notification_records.clear
      server.user_notification_records << poll_user_notification_record

      server.client.read_user_notification(42)

      call = server.calls.last
      assert_equal "PATCH", call.method
      assert_equal "#{USER_NOTIFICATIONS_PATH}/42", call.path
      assert_equal %({"status":"read"}), call.body
    end
  end

  def test_respond_user_notification_posts_the_selected_options
    Drar::Fake::Server.run do |server|
      server.user_notification_records.clear
      server.user_notification_records << poll_user_notification_record

      server.client.respond_user_notification(42, [1, 3])

      call = server.calls.last
      assert_equal "POST", call.method
      assert_equal "#{USER_NOTIFICATIONS_PATH}/42/respond", call.path
      assert_equal %({"selected_options":[1,3]}), call.body
    end
  end

  def test_notification_settings_reads_a_bare_array
    Drar::Fake::Server.run do |server|
      server.notification_setting_records.clear
      server.notification_setting_records << setting_record("requests")
      server.notification_setting_records << setting_record("fulfillment")

      settings = server.client.notification_settings

      assert_equal 2, settings.size
      assert_equal "requests", settings.first["topic"].as_s
      assert_equal NOTIFICATION_SETTINGS_PATH, server.calls.last.path
      assert_nil server.calls.last.query
    end
  end

  def test_notification_setting_reads_one_topic
    Drar::Fake::Server.run do |server|
      server.notification_setting_records.clear
      server.notification_setting_records << setting_record

      record = server.client.notification_setting("requests")

      assert_equal "requests", record["topic"].as_s
      assert_equal "#{NOTIFICATION_SETTINGS_PATH}/requests", server.calls.last.path
    end
  end

  def test_update_notification_setting_sends_only_the_given_fields
    Drar::Fake::Server.run do |server|
      server.notification_setting_records.clear
      server.notification_setting_records << setting_record

      server.client.update_notification_setting("requests", email: false, in_app: true)

      call = server.calls.last
      assert_equal "PUT", call.method
      assert_equal "#{NOTIFICATION_SETTINGS_PATH}/requests", call.path
      assert_equal %({"email":false,"in_app":true}), call.body
    end
  end

  def test_update_notification_setting_sends_every_given_field
    Drar::Fake::Server.run do |server|
      server.notification_setting_records.clear
      server.notification_setting_records << setting_record

      server.client.update_notification_setting("requests", email: true, telegram: false, in_app: true)

      assert_equal %({"email":true,"telegram":false,"in_app":true}), server.calls.last.body
    end
  end

  def test_notifications_require_the_access_token
    Drar::Fake::Server.run do |server|
      client = Drar::Client.new(server.api_url, Drar::Session.new(access_token: "not-the-token"))

      assert_raises(Drar::UnauthorizedError) { client.notifications }
    end
  end
end
