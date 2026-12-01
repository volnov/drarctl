require "./drar/cli"

begin
  exit Drar::CLI.run
rescue ex
  STDERR.puts "Error: #{ex.message}"
  exit 255
end
