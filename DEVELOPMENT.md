# Development

Crystal conventions for `drarctl`.

## Crystal conventions

- Runtime code uses the standard library only: `HTTP::Client`, `JSON`, `URI`,
  `OptionParser`, and for the session file `OpenSSL`, `Base64` and
  `Random::Secure`.
- List explicit `require`s. Do not `require "./drar/*"`, because the glob also picks up the co-located `*_test.cr` files.
- Tokens live in the session file under the temporary directory, or in memory
  for a `Session` built without one. Write them nowhere else, and read
  `DRAR_ACCESS_TOKEN` from nothing but the environment.
- Keep payloads on stdout and prompts, traces and errors on stderr. A pipe on
  stdout must carry only records.
- Map failures to the documented exit codes: `UsageError` is `2`,
  `Drar::Error` is `1`, missing or refused credentials are `4`, anything
  unhandled is `255`.
- Keep the `src/drar/cli/` layout: `command`, `resource`, `flags`, `options`,
  `help`, `formatter`, and one file per resource action.
- Keep methods small enough for Ameba's cyclomatic-complexity rule; split
  parser and dispatcher logic into named helpers.
- Every text file ends with a newline.
- Format with `crystal tool format` and keep `ameba` clean before finishing.

## Tests

Tests are co-located minitest suites named `*_test.cr`. See
[CONTRIBUTION.md](CONTRIBUTION.md) for where they live, the fake API, the CLI
harness and how to write them.

## Documentation

Update the user-facing docs when behavior changes:

- `README.md` for commands, flags and output
- `CHANGES.md` under `## [Unreleased]`
- `RELEASE.md` only when the release procedure changes
- the help text in `src/drar/cli/help.cr` and the command summaries

Keep `README.md` and `CHANGES.md` short and critical. Use small sentences, one per change. Skip non-essential details. Keep code comments short, critical and in small sentences.
