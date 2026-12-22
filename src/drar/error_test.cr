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
    assert_equal "The authorization request is still pending.", error.message.to_s
  end

  def test_a_nested_validation_error_names_the_field_messages
    body = <<-JSON
      {"success":false,"error":{"fields":{"name":["is missing"],"quantity":[{"message":"must be positive"}]}}}
      JSON

    explanation = Drar::Error.explanation(body)

    assert_equal "the server rejected these values\n* name: is missing\n* quantity: must be positive", explanation
  end

  def test_the_validation_aggregate_lists_every_field_from_the_api
    body = <<-JSON
      {"success":false,"error":{"fields":{"name":[{"code":"null","message":"Це поле не може бути порожнім."}],"x_size":[{"code":"null","message":"Це поле не може бути порожнім."}]}}}
      JSON

    assert_equal "the server rejected these values\n* name: Це поле не може бути порожнім.\n* x_size: Це поле не може бути порожнім.", Drar::Error.explanation(body)
  end

  def test_a_nested_validation_error_names_the_fields_in_a_response
    error = Drar::Error.from_response(response(422, <<-JSON)).not_nil!
      {"success":false,"error":{"fields":{"name":["is missing"]}}}
      JSON

    assert_equal "the server rejected these values\n* name: is missing", error.message.to_s
  end

  def test_a_response_that_carries_no_error_builds_none
    assert_nil Drar::Error.from_response(response(200, %({"success":true})))
  end

  def test_a_response_without_a_body_uses_a_generic_message
    error = Drar::Error.from_response(HTTP::Client::Response.new(422)).not_nil!

    assert_instance_of Drar::ClientError, error
    assert_equal "the API refused the request", error.message.to_s
  end

  def test_a_response_with_an_empty_body_uses_a_generic_message
    error = Drar::Error.from_response(response(422, "")).not_nil!

    assert_equal "the API refused the request", error.message.to_s
  end

  def test_an_unauthorized_response_without_an_explanation_refuses_the_credentials
    error = Drar::Error.from_response(response(401, %({"success":false}))).not_nil!

    assert_instance_of Drar::UnauthorizedError, error
    assert_equal "the API refused the credentials", error.message.to_s
    assert_equal 401, error.response.try(&.status_code)
  end

  def test_a_not_found_response_without_an_explanation_refuses_the_request
    error = Drar::Error.from_response(response(404, "")).not_nil!

    assert_instance_of Drar::ClientError, error
    assert_equal "the API refused the request", error.message.to_s
  end

  def test_a_server_error_without_an_explanation_failed_to_serve_the_request
    error = Drar::Error.from_response(response(500, "")).not_nil!

    assert_instance_of Drar::ServerError, error
    assert_equal "the API failed to serve the request", error.message.to_s
  end

  def test_another_status_without_an_explanation_failed_the_request
    error = Drar::Error.from_response(response(600, "")).not_nil!

    assert_instance_of Drar::Error, error
    assert_equal "the API request failed", error.message.to_s
  end

  def test_a_not_found_with_a_body_shows_only_the_body_explanation
    error = Drar::Error.from_response(response(404, %({"error":"unknown record"}))).not_nil!

    assert_instance_of Drar::ClientError, error
    assert_equal "unknown record", error.message.to_s
  end

  def test_a_single_field_error_still_gets_the_header
    body = <<-JSON
      {"error":{"fields":{"name":[{"code":"null","message":"Це поле не може бути порожнім."}]}}}
      JSON

    assert_equal "the server rejected these values\n* name: Це поле не може бути порожнім.", Drar::Error.explanation(body)
  end

  def test_a_non_field_explanation_has_no_header
    body = <<-JSON
      {"error":{"message":"plain text"}}
      JSON

    assert_equal "plain text", Drar::Error.explanation(body)
  end

  def test_a_field_error_prefers_its_message_over_the_code
    body = <<-JSON
      {"success":false,"error":{"fields":{"client_id":[{"code":"invalid","message":"недійсний"}]}}}
      JSON

    assert_equal "the server rejected these values\n* client_id: недійсний", Drar::Error.explanation(body)
  end

  def test_an_invalid_field_error_names_the_field_and_message
    error = Drar::Error.from_response(response(422, <<-JSON)).not_nil!
      {"success":false,"error":{"fields":{"client_id":[{"code":"invalid","message":"недійсний"}]}}}
      JSON

    assert_instance_of Drar::ClientError, error
    assert_equal "the server rejected these values\n* client_id: недійсний", error.message.to_s
  end

  def test_several_field_errors_are_joined_in_body_order
    body = <<-JSON
      {"success":false,"error":{"fields":{"client_id":[{"message":"недійсний"}],"scope":[{"message":"недійсний"}]}}}
      JSON

    assert_equal "the server rejected these values\n* client_id: недійсний\n* scope: недійсний", Drar::Error.explanation(body)
  end

  def test_several_entries_of_one_field_are_joined_in_order
    body = <<-JSON
      {"error":{"fields":{"name":[{"message":"first"},{"message":"second"}],"quantity":[{"message":"third"}]}}}
      JSON

    assert_equal "the server rejected these values\n* name: first\n* name: second\n* quantity: third", Drar::Error.explanation(body)
  end

  def test_an_invalid_field_error_without_a_message_still_names_the_field
    body = <<-JSON
      {"success":false,"error":{"fields":{"client_id":[{"code":"invalid"}]}}}
      JSON

    assert_equal "the server rejected these values\n* client_id: is not valid", Drar::Error.explanation(body)
  end

  def test_field_errors_without_a_message_fall_back_by_code
    body = <<-JSON
      {"error":{"fields":{"name":[{"code":"null"}],"client_id":[{"code":"invalid"}]}}}
      JSON

    assert_equal "the server rejected these values\n* name: is missing\n* client_id: is not valid", Drar::Error.explanation(body)
  end

  def test_a_field_error_with_an_empty_message_falls_back_to_its_code
    body = <<-JSON
      {"error":{"fields":{"name":[{"code":"null","message":""}]}}}
      JSON

    assert_equal "the server rejected these values\n* name: is missing", Drar::Error.explanation(body)
  end

  def test_a_field_error_with_a_whitespace_only_message_falls_back_to_its_code
    body = <<-JSON
      {"error":{"fields":{"name":[{"code":"null","message":"   "}]}}}
      JSON

    assert_equal "the server rejected these values\n* name: is missing", Drar::Error.explanation(body)
  end

  def test_a_field_error_with_a_non_string_message_falls_back_to_its_code
    body = <<-JSON
      {"error":{"fields":{"name":[{"code":"invalid","message":5}]}}}
      JSON

    assert_equal "the server rejected these values\n* name: is not valid", Drar::Error.explanation(body)
  end

  def test_a_field_error_with_an_unknown_code_and_no_message_contributes_nothing
    body = <<-JSON
      {"error":{"fields":{"name":[{"code":"required"}]}}}
      JSON

    assert_nil Drar::Error.explanation(body)
  end

  def test_an_unknown_code_falls_through_to_the_nested_message
    body = <<-JSON
      {"error":{"fields":{"name":[{"code":"required"}]},"message":"still explained"}}
      JSON

    assert_equal "still explained", Drar::Error.explanation(body)
  end

  def test_a_string_field_error_is_joined_with_the_field_name
    body = <<-JSON
      {"error":{"fields":{"name":["is missing"]}}}
      JSON

    assert_equal "the server rejected these values\n* name: is missing", Drar::Error.explanation(body)
  end

  def test_an_empty_string_field_error_contributes_nothing
    body = <<-JSON
      {"error":{"fields":{"name":[""]}}}
      JSON

    assert_nil Drar::Error.explanation(body)
  end

  def test_a_null_field_error_keeps_the_server_message
    body = <<-JSON
      {"success":false,"error":{"fields":{"name":[{"code":"null","message":"Це поле не може бути порожнім."}]}}}
      JSON

    assert_equal "the server rejected these values\n* name: Це поле не може бути порожнім.", Drar::Error.explanation(body)
  end

  def test_null_field_errors_name_the_field_and_message
    body = <<-JSON
      {"success":false,"error":{"fields":{"x_size":[{"code":"null","message":"This field cannot be null."}],"y_size":[{"code":"null","message":"This field cannot be null."}]}}}
      JSON

    assert_equal "the server rejected these values\n* x_size: This field cannot be null.\n* y_size: This field cannot be null.", Drar::Error.explanation(body)
  end

  def test_null_field_errors_name_the_fields_and_messages_in_a_response
    error = Drar::Error.from_response(response(422, <<-JSON)).not_nil!
      {"success":false,"error":{"fields":{"x_size":[{"code":"null","message":"This field cannot be null."}],"y_size":[{"code":"null","message":"This field cannot be null."}]}}}
      JSON

    assert_instance_of Drar::ClientError, error
    assert_equal "the server rejected these values\n* x_size: This field cannot be null.\n* y_size: This field cannot be null.", error.message.to_s
  end

  def test_a_field_error_with_another_code_keeps_its_message
    body = <<-JSON
      {"success":false,"error":{"fields":{"name":[{"code":"required","message":"must not be blank"}]}}}
      JSON

    assert_equal "the server rejected these values\n* name: must not be blank", Drar::Error.explanation(body)
  end

  def test_a_field_error_with_only_a_message_keeps_its_message
    body = <<-JSON
      {"success":false,"error":{"fields":{"quantity":[{"message":"must be positive"}]}}}
      JSON

    assert_equal "the server rejected these values\n* quantity: must be positive", Drar::Error.explanation(body)
  end

  def test_field_errors_that_contribute_nothing_leave_the_explanation_nil
    body = <<-JSON
      {"error":{"fields":{"name":[null,5,[],"",{"code":"required"}]}}}
      JSON

    assert_nil Drar::Error.explanation(body)
  end

  def test_invalid_field_entries_are_ignored_among_valid_ones
    body = <<-JSON
      {"error":{"fields":{"name":[null,{"message":"first"},5,{"code":"required"},{"message":"second"}]}}}
      JSON

    assert_equal "the server rejected these values\n* name: first\n* name: second", Drar::Error.explanation(body)
  end

  def test_empty_fields_leave_the_explanation_nil
    assert_nil Drar::Error.explanation(%({"error":{"fields":{}}}))
  end

  def test_fields_that_are_not_an_object_leave_the_explanation_nil
    assert_nil Drar::Error.explanation(%({"error":{"fields":[]}}))
  end

  def test_fields_that_are_a_string_leave_the_explanation_nil
    assert_nil Drar::Error.explanation(%({"error":{"fields":{"name":"not an array"}}}))
  end

  def test_a_field_value_that_is_not_an_array_is_skipped
    body = <<-JSON
      {"error":{"fields":{"name":"not an array","quantity":[{"message":"must be positive"}]}}}
      JSON

    assert_equal "the server rejected these values\n* quantity: must be positive", Drar::Error.explanation(body)
  end

  def test_a_field_with_an_empty_entries_array_is_skipped
    assert_nil Drar::Error.explanation(%({"error":{"fields":{"name":[]}}}))
  end

  def test_a_top_level_error_description_is_the_explanation
    assert_equal "Bad scope", Drar::Error.explanation(%({"error_description":"Bad scope"}))
  end

  def test_a_top_level_message_is_the_explanation
    assert_equal "Bad scope", Drar::Error.explanation(%({"message":"Bad scope"}))
  end

  def test_a_top_level_message_wins_over_field_errors
    body = <<-JSON
      {"message":"plain text","error":{"fields":{"name":[{"code":"null","message":"Це поле не може бути порожнім."}]}}}
      JSON

    assert_equal "plain text", Drar::Error.explanation(body)
  end

  def test_a_top_level_error_description_wins_over_field_errors
    body = <<-JSON
      {"error_description":"Bad scope","error":{"fields":{"name":[{"code":"null","message":"Це поле не може бути порожнім."}]}}}
      JSON

    assert_equal "Bad scope", Drar::Error.explanation(body)
  end

  def test_field_errors_win_over_a_nested_error_message
    body = <<-JSON
      {"error":{"fields":{"name":[{"code":"null","message":"Це поле не може бути порожнім."}]},"message":"still explained"}}
      JSON

    assert_equal "the server rejected these values\n* name: Це поле не може бути порожнім.", Drar::Error.explanation(body)
  end

  def test_a_string_error_is_the_explanation
    assert_equal "Bad scope", Drar::Error.explanation(%({"error":"Bad scope"}))
  end

  def test_a_nested_error_message_is_the_explanation
    assert_equal "Bad scope", Drar::Error.explanation(%({"error":{"message":"Bad scope"}}))
  end

  def test_a_nested_error_code_is_the_explanation
    assert_equal "invalid_grant", Drar::Error.explanation(%({"error":{"code":"invalid_grant"}}))
  end

  def test_a_top_level_errors_array_is_the_explanation
    assert_equal "first; second", Drar::Error.explanation(%({"errors":["first",{"message":"second"}]}))
  end

  def test_a_data_errors_array_is_the_explanation
    assert_equal "first; second", Drar::Error.explanation(%({"data":{"errors":["first",{"message":"second"}]}}))
  end

  def test_a_nil_body_has_no_explanation
    assert_nil Drar::Error.explanation(nil)
  end

  def test_a_blank_body_has_no_explanation
    assert_nil Drar::Error.explanation("")
    assert_nil Drar::Error.explanation("   ")
  end

  def test_invalid_json_has_no_explanation
    assert_nil Drar::Error.explanation("not json")
  end

  def test_json_that_is_not_an_object_has_no_explanation
    ["null", "[]", "5", %("text")].each do |body|
      assert_nil Drar::Error.explanation(body), body
    end
  end

  def test_a_body_without_an_error_key_has_no_explanation
    assert_nil Drar::Error.explanation(%({"success":false}))
  end
end
