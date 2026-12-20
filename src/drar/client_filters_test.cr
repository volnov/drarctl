require "minitest/autorun"

require "../drar"
require "./fake"

# :nodoc:
class ClientFiltersTest < Minitest::Test
  def test_requests_sends_filters_after_the_page
    Drar::Fake::Server.run do |server|
      server.client.requests(page: 1, per_page: 5, filters: {"type" => "print"})

      assert_equal "page=1&per_page=5&type=print", server.calls.last.query
    end
  end

  def test_fulfillment_requests_sends_filters_after_the_page
    Drar::Fake::Server.run do |server|
      server.client.fulfillment_requests(
        page: 2,
        per_page: 3,
        filters: {"archived" => "true", "request_type" => "soldering"},
      )

      assert_equal "page=2&per_page=3&archived=true&request_type=soldering", server.calls.last.query
    end
  end

  def test_fulfillment_reports_sends_filters_after_the_page
    Drar::Fake::Server.run do |server|
      server.client.fulfillment_reports(
        page: 1,
        per_page: 5,
        filters: {"day_start" => "2025-05-01"},
      )

      assert_equal "page=1&per_page=5&day_start=2025-05-01", server.calls.last.query
    end
  end

  def test_filters_are_empty_by_default
    Drar::Fake::Server.run do |server|
      server.client.requests(page: 2, per_page: 3)

      assert_equal "page=2&per_page=3", server.calls.last.query
    end
  end

  def test_requests_filters_cannot_override_the_page
    Drar::Fake::Server.run do |server|
      server.client.requests(
        page: 2,
        per_page: 3,
        filters: {"page" => "9", "per_page" => "8", "type" => "print"},
      )

      assert_equal "page=2&per_page=3&type=print", server.calls.last.query
    end
  end

  def test_fulfillment_reports_filters_cannot_override_the_page
    Drar::Fake::Server.run do |server|
      server.client.fulfillment_reports(
        page: 3,
        per_page: 4,
        filters: {"page" => "9", "per_page" => "8", "sort" => "created_at"},
      )

      assert_equal "page=3&per_page=4&sort=created_at", server.calls.last.query
    end
  end
end
