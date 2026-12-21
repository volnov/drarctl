# The choices the printer commands share.

require "../../options"

module Drar
  module CLI
    # The statuses a printer can be in, and the reader for `--status`.
    module PrinterStatus
      STATUSES = %w[working updating broken maintenance]

      # The status `--status` names, refusing an empty or unknown one.
      def self.read(options : Options) : String?
        value = options.flags["status"]
        return if value.nil?
        raise UsageError.new("--status needs a value") if value.empty?
        return value if STATUSES.includes?(value)

        raise UsageError.new("--status must be one of #{STATUSES.join(", ")}")
      end
    end
  end
end
