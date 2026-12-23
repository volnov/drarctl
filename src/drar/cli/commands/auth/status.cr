require "json"
require "uri"

require "../../command"

module Drar
  module CLI
    # Shows the stored session, and checks its token with the API.
    #
    # The token is masked in the report, so the report is safe to paste into a
    # bug report.
    class AuthStatus < Command
      getter resource : String = "auth"
      getter action : String = "status"
      getter summary : String = "Show the session's sign-in state, verified with the API"

      def run(options : Options, output : IO) : Int32
        formatter = options.formatter
        host = host_name(options.api_url)
        file = options.session.file.try(&.path)

        begin
          token = options.session.access_token
          expires = options.session.expires_at
        rescue ex : Drar::Error
          return report(formatter, options.api_url, output, host, file, "unreadable", error: ex.message.to_s)
        end

        if token.nil? && options.session.refreshable?
          begin
            options.client.refresh!
            token = options.session.access_token
            expires = options.session.expires_at
          rescue ex : Drar::Error
            return report(
              formatter, options.api_url, output, host, file, "expired",
              expires_at: expires.try(&.to_utc.to_rfc3339), error: ex.message.to_s,
            )
          end
        end

        return report(formatter, options.api_url, output, host, file, "signed_out") unless token

        if options.session.expired?
          masked = mask(token)
          stored_expiry = expires.try(&.to_utc.to_rfc3339)
          if options.session.refreshable?
            begin
              options.client.refresh!
              token = options.session.access_token
              expires = options.session.expires_at
            rescue ex : Drar::Error
              return report(
                formatter, options.api_url, output, host, file, "expired",
                token: masked, expires_at: stored_expiry, error: ex.message.to_s,
              )
            end
          else
            return report(
              formatter, options.api_url, output, host, file, "expired",
              token: masked, expires_at: stored_expiry,
              error: "the token expired and the session cannot be refreshed",
            )
          end
        end

        return report(formatter, options.api_url, output, host, file, "signed_out") unless token

        verify(options, formatter, output, host, file, token, expires)
      end

      # Asks the API who the token belongs to, and reports what it says.
      private def verify(
        options : Options,
        formatter : Formatter,
        output : IO,
        host : String,
        file : String?,
        token : String,
        expires : Time?,
      ) : Int32
        masked = mask(token)

        begin
          me = Fields.unwrap(options.client.verify_token(token))
          name = account(me)
          unless name
            return report(formatter, options.api_url, output, host, file, "unreachable", token: masked, error: "the API returned no account")
          end

          expires_at = Fields.text_field(me, "expires_at") || expires.try(&.to_utc.to_rfc3339)

          report(
            formatter, options.api_url, output, host, file, "ok",
            account: name,
            token: masked,
            scopes: scopes(me),
            expires_at: expires_at,
          )
        rescue ex : Drar::UnauthorizedError
          report(formatter, options.api_url, output, host, file, "invalid", token: masked, error: ex.message.to_s)
        rescue ex : Drar::Error
          report(formatter, options.api_url, output, host, file, "unreachable", token: masked, error: ex.message.to_s)
        rescue JSON::ParseException
          report(formatter, options.api_url, output, host, file, "unreachable", token: masked, error: "the API returned no account")
        end
      end

      # Writes one report, and returns the exit code its state means.
      private def report(
        formatter : Formatter,
        api_url : String,
        output : IO,
        host : String,
        file : String?,
        state : String,
        account : String? = nil,
        token : String? = nil,
        scopes : Array(String) = [] of String,
        expires_at : String? = nil,
        error : String? = nil,
      ) : Int32
        if formatter.is_a?(TextFormatter)
          text(formatter, output, host, file, state, account, token, scopes, expires_at, error)
        else
          formatter.single output, record(api_url, host, file, state, account, token, scopes, expires_at, error)
        end

        exit_code(state)
      end

      private def exit_code(state : String) : Int32
        case state
        when "ok"                               then EXIT_SUCCESS
        when "signed_out", "invalid", "expired" then EXIT_UNAUTHORIZED
        else                                         EXIT_FAILURE
        end
      end

      private def record(
        api_url : String,
        host : String,
        file : String?,
        state : String,
        account : String?,
        token : String?,
        scopes : Array(String),
        expires_at : String?,
        error : String?,
      ) : Record
        Record{
          "host"           => host,
          "api_url"        => api_url,
          "logged_in"      => state == "ok" ? "yes" : "no",
          "account"        => account,
          "session_file"   => file,
          "active_account" => state == "ok" ? "yes" : "no",
          "token"          => token,
          "token_scopes"   => scopes,
          "expires_at"     => expires_at,
          "status"         => state,
          "error"          => error,
        }
      end

      # The gh-style report: the host, then one indented line per fact.
      private def text(
        formatter : TextFormatter,
        io : IO,
        host : String,
        file : String?,
        state : String,
        account : String?,
        token : String?,
        scopes : Array(String),
        expires_at : String?,
        error : String?,
      ) : Nil
        color = formatter.color?(io)
        location = file || "none"

        io.puts color ? "#{TextFormatter::BOLD}#{host}#{TextFormatter::RESET}" : host

        if state == "ok"
          io.puts "  #{mark(color, "✓", TextFormatter::GREEN)} Logged in to #{host} account #{account || "unknown"} (#{location})"
          bullet io, color, "Active account", "true"
          bullet io, color, "Token", token
          bullet io, color, "Token scopes", scopes.map { |scope| "'#{scope}'" }.join(", ") unless scopes.empty?
          bullet io, color, "Expires at", expires_at if expires_at
        else
          problem io, color, host, location, state, token, expires_at, error
        end
      end

      private def problem(
        io : IO,
        color : Bool,
        host : String,
        location : String,
        state : String,
        token : String?,
        expires_at : String?,
        error : String?,
      ) : Nil
        case state
        when "signed_out"
          io.puts "  #{mark(color, "X", TextFormatter::RED)} Not logged in (#{location})"
          hint io, "Run 'drarctl auth login' to sign in."
        when "expired"
          io.puts "  #{mark(color, "X", TextFormatter::RED)} The session for #{host} expired (#{location})"
          bullet io, color, "Token", token
          bullet io, color, "Expires at", expires_at
          hint io, error || "Run 'drarctl auth login' to sign in again."
        when "invalid"
          io.puts "  #{mark(color, "X", TextFormatter::RED)} The token for #{host} is invalid or expired (#{location})"
          hint io, "Run 'drarctl auth login' to sign in again."
        when "unreachable"
          io.puts "  #{mark(color, "!", TextFormatter::YELLOW)} Could not verify the token with #{host}: #{error}"
          hint io, "Run 'drarctl auth status' again when the API is available."
        when "unreadable"
          io.puts "  #{mark(color, "X", TextFormatter::RED)} #{error}"
          hint io, "Run 'drarctl auth login' to replace it."
        end
      end

      private def mark(color : Bool, symbol : String, code : String) : String
        color ? "#{code}#{symbol}#{TextFormatter::RESET}" : symbol
      end

      private def bullet(io : IO, color : Bool, name : String, value : String?) : Nil
        return unless value

        label = "- #{name}:"
        label = "#{TextFormatter::DIM}#{label}#{TextFormatter::RESET}" if color
        io.puts "  #{label} #{value}"
      end

      private def hint(io : IO, text : String) : Nil
        io.puts "  - #{text}"
      end

      # The host the API URL names, or the URL itself when it names none.
      private def host_name(api_url : String) : String
        URI.parse(api_url).host || api_url
      rescue URI::Error
        api_url
      end

      # The account the API reports: a name when it has one, its id otherwise.
      private def account(me : JSON::Any) : String?
        %w[username login name email user_id].each do |key|
          value = Fields.text_value(me, key)
          return value if value
        end

        nil
      end

      # The scopes the token was granted, as the API lists them.
      private def scopes(me : JSON::Any) : Array(String)
        scope = Fields.text_value(me, "scope")
        return [] of String unless scope

        scope.split(/[\s,]+/).reject(&.empty?)
      end

      # Keeps the ends of a long token recognizable and the rest unreadable. A
      # short token is masked whole, so no token is ever shown in full.
      private def mask(token : String) : String
        return "*" * token.size if token.size < 16

        "#{token[0, 4]}#{"*" * (token.size - 8)}#{token[-4, 4]}"
      end
    end

    register AuthStatus.new
  end
end
