require "http/client"
require "json"

module Drar
  # Base class of every error raised by the client. Rescue it to catch any of
  # them.
  class Error < Exception
    # The response that carried the error, or `nil` when the error was not
    # raised for one.
    getter response : HTTP::Client::Response?

    def initialize(message : String? = nil, cause : Exception? = nil, *, @response : HTTP::Client::Response? = nil)
      super(message, cause)
    end

    # Builds the error matching an HTTP response, or `nil` when the response
    # carries no error.
    def self.from_response(response : HTTP::Client::Response) : Error?
      status = response.status
      return if status.code < 400

      message = "#{status.code} #{status.description || response.status_message}".strip
      explanation = explanation(response.body)
      message = "#{message}: #{explanation}" if explanation

      case
      when status.unauthorized? then UnauthorizedError.new(message, response: response)
      when status.client_error? then ClientError.new(message, response: response)
      when status.server_error? then ServerError.new(message, response: response)
      else                           Error.new(message, response: response)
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
      return error.try(&.as_s?).presence if error.try(&.as_s?)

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
      hash = fields.try(&.as_h?)
      return unless hash

      messages = [] of String
      hash.each do |field, entries|
        list = entries.as_a?
        next unless list

        list.each do |entry|
          message = field_error_message(field, entry)
          messages << message if message
        end
      end

      messages.join("; ").presence
    end

    private def self.field_error_message(field : String, entry : JSON::Any) : String?
      if hash = entry.as_h?
        case hash["code"]?.try(&.as_s?)
        when "invalid"
          return "#{field} is not valid"
        when "null"
          return "#{field} is missing"
        end
      end

      error_message(entry)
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
