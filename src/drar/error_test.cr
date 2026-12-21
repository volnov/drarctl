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

  def test_an_invalid_field_error_names_the_field_and_status
    error = Drar::Error.from_response(response(422, <<-JSON)).not_nil!
      {"success":false,"error":{"fields":{"client_id":[{"code":"invalid","message":"недійсний"}]}}}
      JSON

    assert_instance_of Drar::ClientError, error
    assert_match "422 Unprocessable Entity", error.message.to_s
    assert_match "client_id is not valid", error.message.to_s
  end

  def test_an_invalid_field_error_explains_the_field
    body = <<-JSON
      {"success":false,"error":{"fields":{"client_id":[{"code":"invalid","message":"недійсний"}]}}}
      JSON

    assert_equal "client_id is not valid", Drar::Error.explanation(body)
  end

  def test_several_invalid_fields_are_joined_in_body_order
    body = <<-JSON
      {"success":false,"error":{"fields":{"client_id":[{"code":"invalid","message":"недійсний"}],"scope":[{"code":"invalid","message":"недійсний"}]}}}
      JSON

    assert_equal "client_id is not valid; scope is not valid", Drar::Error.explanation(body)
  end

  def test_an_invalid_field_error_without_a_message_still_names_the_field
    body = <<-JSON
      {"success":false,"error":{"fields":{"client_id":[{"code":"invalid"}]}}}
      JSON

    assert_equal "client_id is not valid", Drar::Error.explanation(body)
  end

  def test_a_field_error_with_another_code_keeps_its_message
    body = <<-JSON
      {"success":false,"error":{"fields":{"name":[{"code":"required","message":"must not be blank"}]}}}
      JSON

    assert_equal "must not be blank", Drar::Error.explanation(body)
  end

  def test_a_field_error_with_only_a_message_keeps_its_message
    body = <<-JSON
      {"success":false,"error":{"fields":{"quantity":[{"message":"must be positive"}]}}}
      JSON

    assert_equal "must be positive", Drar::Error.explanation(body)
  end

  def test_a_null_field_error_explains_the_fields_as_missing
    body = <<-JSON
      {"success":false,"error":{"fields":{"x_size":[{"code":"null","message":"This field cannot be null."}],"y_size":[{"code":"null","message":"This field cannot be null."}]}}}
      JSON

    assert_equal "x_size is missing; y_size is missing", Drar::Error.explanation(body)
  end

  def test_a_null_field_error_names_the_missing_fields_in_a_response
    error = Drar::Error.from_response(response(422, <<-JSON)).not_nil!
      {"success":false,"error":{"fields":{"x_size":[{"code":"null","message":"This field cannot be null."}],"y_size":[{"code":"null","message":"This field cannot be null."}]}}}
      JSON

    assert_instance_of Drar::ClientError, error
    assert_match "422 Unprocessable Entity", error.message.to_s
    assert_match "x_size is missing", error.message.to_s
    assert_match "y_size is missing", error.message.to_s
  end
end
