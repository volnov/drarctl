require "http/server"
require "json"
require "openssl"
require "socket"

require "./server"

module Drar
  module Fake
    # A TLS stand-in for the API, served from the test process with a
    # self-signed certificate valid for "localhost" rather than the loopback
    # address clients connect to.
    class TLSServer
      CERTIFICATE = File.expand_path("fixtures/tls-cert.pem", __DIR__)
      PRIVATE_KEY = File.expand_path("fixtures/tls-key.pem", __DIR__)

      getter calls : Array(Call) = Array(Call).new

      @server : HTTP::Server
      @tls_context : OpenSSL::SSL::Context::Server
      @address : Socket::IPAddress?

      def initialize
        @tls_context = OpenSSL::SSL::Context::Server.new
        @tls_context.certificate_chain = CERTIFICATE
        @tls_context.private_key = PRIVATE_KEY
        @server = HTTP::Server.new { |context| handle(context) }
      end

      # Serves for the duration of the block, closing after it.
      def self.run(&)
        server = new
        server.start

        begin
          yield server
        ensure
          server.close
        end
      end

      def start : Socket::IPAddress
        @address ||= begin
          bound = @server.bind_tls("127.0.0.1", 0, @tls_context)
          spawn { @server.listen unless @server.closed? }
          bound
        end
      end

      def address : Socket::IPAddress
        start
      end

      def close : Nil
        @server.close unless @server.closed?
      end

      # The HTTPS base URL a client can be pointed at.
      def api_url : String
        "https://#{address.address}:#{address.port}"
      end

      private def handle(context : HTTP::Server::Context) : Nil
        request = context.request
        body = request.body.try(&.gets_to_end)
        calls << Call.new(request.method, request.path, request.query, request.headers, body)
        context.response.content_type = "application/json"

        if request.method == "GET" && request.path == Client::ME_PATH
          context.response.print({
            "user_id"       => 1,
            "connection_id" => 2,
            "client_id"     => Server::CLIENT_ID,
            "scope"         => "user read:requests",
            "expires_at"    => "2026-11-30T23:00:00Z",
          }.to_json)
        else
          context.response.status = HTTP::Status::NOT_FOUND
          context.response.print({success: false}.to_json)
        end
      end
    end
  end
end
