require "http/client"
require "json"

module Drar
  # Base class of every error raised by the client. Rescue it to catch any of
  # them.
  class Error < Exception
    # The response that carried the error, or `nil` when the error was not
    # raised for one.
    getter response : HTTP::Client::Response?

    # The field-level validation errors the API sent, as `{field, message}`
    # pairs in body order.
    getter field_errors : Array(Tuple(String, String))

    def initialize(
      message : String? = nil,
      cause : Exception? = nil,
      *,
      @response : HTTP::Client::Response? = nil,
      @field_errors : Array(Tuple(String, String)) = [] of Tuple(String, String),
    )
      super(message, cause)
    end

    # Builds the error matching an HTTP response, or `nil` when the response
    # carries no error.
    def self.from_response(response : HTTP::Client::Response) : Error?
      status = response.status
      return if status.code < 400

      fields = field_errors_from(response.body)
      message = if fields.empty?
                  explanation(response.body) || generic_message(status)
                else
                  validation_message(fields)
                end

      case
      when status.unauthorized? then UnauthorizedError.new(message, response: response, field_errors: fields)
      when status.client_error? then ClientError.new(message, response: response, field_errors: fields)
      when status.server_error? then ServerError.new(message, response: response, field_errors: fields)
      else                           Error.new(message, response: response, field_errors: fields)
      end
    end

    # The message for a response whose body explains nothing.
    private def self.generic_message(status : HTTP::Status) : String
      case
      when status.unauthorized? then "the API refused the credentials"
      when status.client_error? then "the API refused the request"
      when status.server_error? then "the API failed to serve the request"
      else                           "the API request failed"
      end
    end

    # What the API says about the request in words, or `nil` when the body
    # carries nothing readable.
    def self.explanation(body : String?) : String?
      return if body.nil? || body.blank?

      json = JSON.parse(body)
      return unless json.as_h?

      top_level(json) || messages(json["errors"]?) || messages(json["data"]?.try(&.as_h?).try(&.["errors"]?))
    rescue JSON::ParseException
      nil
    end

    private def self.top_level(json : JSON::Any) : String?
      %w[error_description message].each do |key|
        value = json[key]?.try(&.as_s?).presence
        return value if value
      end

      error = json["error"]?
      if message = error.try(&.as_s?)
        return message.presence
      end

      nested = error.try(&.as_h?)
      return unless nested

      if fields = fields_message(nested["fields"]?)
        return fields
      end

      %w[message code].each do |key|
        value = nested[key]?.try(&.as_s?).presence
        return value if value
      end

      nil
    end

    private def self.fields_message(fields : JSON::Any?) : String?
      entries = field_entries(fields)
      return if entries.empty?

      validation_message(entries)
    end

    # The field errors the response carries, when they are what the body
    # explains. A top-level message or string error takes precedence.
    private def self.field_errors_from(body : String?) : Array(Tuple(String, String))
      return [] of Tuple(String, String) if body.nil? || body.blank?

      json = JSON.parse(body)
      return [] of Tuple(String, String) unless json.as_h?

      %w[error_description message].each do |key|
        return [] of Tuple(String, String) if json[key]?.try(&.as_s?).presence
      end
      return [] of Tuple(String, String) if json["error"]?.try(&.as_s?).presence

      nested = json["error"]?.try(&.as_h?)
      return [] of Tuple(String, String) unless nested

      field_entries(nested["fields"]?)
    rescue JSON::ParseException
      [] of Tuple(String, String)
    end

    private def self.field_entries(fields : JSON::Any?) : Array(Tuple(String, String))
      hash = fields.try(&.as_h?)
      return [] of Tuple(String, String) unless hash

      entries = [] of Tuple(String, String)
      hash.each do |field, value|
        list = value.as_a?
        next unless list

        list.each do |entry|
          message = field_error_message(entry)
          entries << {field, message} if message
        end
      end
      entries
    end

    private def self.field_error_message(entry : JSON::Any) : String?
      if hash = entry.as_h?
        message = hash["message"]?.try(&.as_s?).presence
        return message if message

        return case hash["code"]?.try(&.as_s?)
        when "invalid" then "is not valid"
        when "null"    then "is missing"
        end
      end

      entry.as_s?.presence
    end

    private def self.validation_message(entries : Array(Tuple(String, String))) : String
      bullets = entries.map { |field, message| "* #{field}: #{message}" }
      (["the server rejected these values"] + bullets).join("\n")
    end

    private def self.messages(errors : JSON::Any?) : String?
      list = errors.try(&.as_a?)
      return unless list

      found = list.compact_map { |entry| error_message(entry) }
      return if found.empty?

      found.join("; ")
    end

    private def self.error_message(entry : JSON::Any) : String?
      return entry.as_s? if entry.as_s?

      hash = entry.as_h?
      return unless hash

      hash["message"]?.try(&.as_s?).presence
    end
  end

  # The request was rejected: the status is in the `4xx` range.
  class ClientError < Error
  end

  # The credentials are missing, wrong or expired: the status is `401`.
  class UnauthorizedError < ClientError
  end

  # The API failed to serve the request: the status is in the `5xx` range.
  class ServerError < Error
  end

  # A credential the command needs was neither passed nor in the environment.
  class MissingCredentialError < Error
  end

  # The API could not be reached: DNS, connection, timeout or TLS.
  class NetworkError < Error
  end

  # The OAuth token endpoint answered with an OAuth error code, e.g.
  # `authorization_pending`.
  class OAuthError < Error
    getter code : String
    getter description : String?

    def initialize(@code : String, @description : String? = nil)
      message = @description.presence || @code
      super(message)
    end
  end
end
