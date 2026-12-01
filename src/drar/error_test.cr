require "minitest/autorun"

require "./error"

# :nodoc:
class ErrorTest < Minitest::Test
  def response(status : Int32, body : String) : HTTP::Client::Response
    HTTP::Client::Response.new(status, body: body)
  end

  def test_a_nested_oauth_error_names_the_message
    error = Drar::Error.from_response(response(400, <<-JSON)).not_nil!
      {"success":false,"error":{"code":"authorization_pending","message":"The authorization request is still pending."}}
      JSON

    assert_instance_of Drar::ClientError, error
    assert_match "400 Bad Request", error.message.to_s
    assert_match "The authorization request is still pending.", error.message.to_s
  end

  def test_a_nested_validation_error_names_the_field_messages
    body = <<-JSON
      {"success":false,"error":{"fields":{"name":["is missing"],"quantity":[{"message":"must be positive"}]}}}
      JSON

    explanation = Drar::Error.explanation(body)

    assert_equal "is missing; must be positive", explanation
  end

  def test_a_nested_validation_error_names_the_fields_in_a_response
    error = Drar::Error.from_response(response(422, <<-JSON)).not_nil!
      {"success":false,"error":{"fields":{"name":["is missing"]}}}
      JSON

    assert_match "422", error.message.to_s
    assert_match "is missing", error.message.to_s
  end

  def test_a_response_that_carries_no_error_builds_none
    assert_nil Drar::Error.from_response(response(200, %({"success":true})))
  end
end
