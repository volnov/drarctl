# Drarctl agents

Start here, then read the document for the task:

- [DEVELOPMENT.md](../../DEVELOPMENT.md) — Crystal conventions.
- [CONTRIBUTION.md](../../CONTRIBUTION.md) — checks to run, where tests live and
  how to write them.
- [RELEASE.md](../../RELEASE.md) — release procedure.

## Agent-only rules

- Tests for an implementation you wrote are written by a separate agent. Do not
  write or edit your own tests.
- After the suites pass, get an independent review from a fresh agent with no
  implementation context.
- Never commit, tag or push until the user explicitly asks.
