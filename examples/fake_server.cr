require "log"

require "../src/drarctl/fake"

Log.setup(:info)

# Code an application writes itself. It takes a client and nothing else, so a
# test can hand it one the fake built.
class RequestCounter
  def initialize(@client : Drar::Client)
  end

  def count : Int32
    @client.requests.total_count
  end

  def last_call : String?
    @client.requests.records.first?.try { |record| record["id"]?.try(&.to_s) }
  end
end

Drar::Fake::Server.run do |server|
  counter = RequestCounter.new(server.client)

  Log.info { "Requests the fake holds: #{counter.count}" }
  Log.info { "First request id: #{counter.last_call}" }

  # Every call the code sent is kept, so a test can assert on the wire.
  call = server.calls.last
  Log.info { "Last call: #{call.method} #{call.path}?#{call.query}" }

  # The fake can act like an API that needs attention:
  server.pending_polls = 1
  Log.info { "A device poll is pending until the second one" }

  server.rotate_access_token!
  Log.info { "Access token rotated; a client with a refresh token retries once" }
end
