# Contributing

Thanks for helping with `drarctl`. This file explains where tests live and how
to write a test that fits the existing suites.

Start with [.agents/agents.md](.agents/agents.md) for the agent workflow and
[DEVELOPMENT.md](DEVELOPMENT.md) for Crystal conventions, setup and commands.

Before finishing any change, all of these must pass:

```shell
rake fmt lint test
crystal build src/cli.cr -o bin/drarctl
```

## Where tests live

Tests are co-located with the code they cover and end in `_test.cr`. The
`Rakefile` collects every `src/**/*_test.cr` (excluding `lib/`) for
`rake test:all`.

- Command tests: `src/drar/cli/commands/*_test.cr`
- CLI dispatch, options and formatters: `src/drar/cli/**/*_test.cr`
- Library tests: `src/drar/*_test.cr`

`src/drar/fake/server.cr` and `src/drar/cli/test_helper.cr` are shared test
support, not suites of their own.

## Writing a test

Tests use [minitest.cr](https://github.com/ysbaddaden/minitest.cr). Name the
file after the code under test and keep the suite focused.

### Testing the client

`Drar::Fake::Server` is the API. Do not stub `HTTP::Client` and do not talk to
a real host.

```crystal
require "minitest/autorun"

require "./client"
require "./fake"

# :nodoc:
class ClientTest < Minitest::Test
  def test_requests_reads_one_page
    Drar::Fake::Server.run do |server|
      client = server.client

      page = client.requests(page: 1, per_page: 1)

      assert_equal 2, page.total_count
      assert_equal 2, page.total_pages
      assert_equal 1, page.records.size
      assert_equal "/api/requests", server.calls.last.path
    end
  end
end
```

A suite that wants a fresh server per case starts and closes it itself:

```crystal
def setup
  @server = Drar::Fake::Server.new
  @server.start
end

def teardown
  @server.close
end
```

Useful fake-server state for error handling:

```crystal
server.pending_polls = 1        # one authorization_pending, then success
server.slow_down_polls = 1      # one slow_down, then success
server.deny = true              # access_denied
server.expired = true           # expired device code
server.rotate_access_token!     # force refresh-once-on-401
server.calls                    # method/path/query/body of every call
```

### Testing a command

Use `Drar::CLI::TestHelper`. It calls the dispatcher in process and returns the
exit code, stdout and stderr. `api_env(server)` points the run at the fake and
signs it in; `signed_out_env(server)` omits the token.

```crystal
require "minitest/autorun"

require "../../cli"
require "../../cli/test_helper"

# :nodoc:
class RequestsGetTest < Minitest::Test
  include Drar::CLI::TestHelper

  def test_get_prints_one_request
    with_server do |server|
      code, output, error = run_cli(["requests", "get", "1"], api_env(server))

      assert_equal 0, code
      assert_includes output, "Tourniquet"
      assert_empty error
    end
  end

  def test_get_without_parameters_is_a_usage_error
    code, output, error = run_cli(["requests", "get"], Hash(String, String).new)

    assert_equal 2, code
    assert_empty output
    assert_match "requests get needs one argument", error
  end
end
```

`run_cli` takes extra arguments when a test needs them:

```crystal
run_cli(args, env, commands, input, session: Drar::Session.new(access_token: "a"))
```

- `commands` replaces the registry for stub-command tests.
- `input` is the IO `auth login` reads a prompt from.
- `session` is an explicit in-memory session, so a test never touches the real
  session file under the XDG state directory.

### What to assert

A command test should usually cover:

- the exit code (`0`, `1`, `2`, `4`, `255`)
- the payload on **stdout**, and that stderr is empty on success
- prompts, verbose traces and error messages on **stderr**
- the arguments the command took (`Command::Arity`)
- the request the fake server received (`server.calls`)
- `--format=text`, `--format=json` and `--format=markdown` where the output
  shape matters
- the failure path: missing credentials, refused credentials, `404`, bad flags

Keep secrets and tokens out of assertions unless the test is specifically
about token handling or redaction.

## Running tests

Whole suite, exactly as CI does:

```shell
rake test:all
```

One file while iterating:

```shell
crystal run src/drar/cli/commands/requests_test.cr
```

One test case:

```shell
crystal run src/drar/cli/commands/requests_test.cr -- -n test_get_writes_every_field_of_one_request
```

Through rake:

```shell
TESTOPTS="-n /info/" rake test:all
```

Tests must be deterministic: no real network, no subprocess, no WebMock, no
`sleep` greater than the fake server's zero interval, and no dependence on test
order. One server per test case is the default.

## Test ownership and review

- AI agents must not write or edit tests for an implementation they wrote; a
  separate agent writes those tests. This rule is for agents only — human
  contributors may write tests alongside their implementation.
- After the suites pass, an AI implementation gets an independent review from a
  fresh agent with no implementation context. Human contributors use the normal
  code review process.
- Never merge or push with a failing format, lint or test run.

## Documentation

When behavior changes, update:

- `README.md` for the user-facing commands and flags
- `CHANGES.md` under `## [Unreleased]`
- `RELEASE.md` only when the release procedure itself changes
- the relevant help text in `src/drar/cli/help.cr` and the command summaries

Keep `README.md` and `CHANGES.md` entries short and critical. Use one small sentence per change. Skip details not needed to use or upgrade the tool. Keep code comments short, critical and in small sentences.
