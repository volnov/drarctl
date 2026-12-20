# Drarctl agents

Start here, then read the document for the task:

- [DEVELOPMENT.md](../../DEVELOPMENT.md) — Crystal conventions.
- [CONTRIBUTION.md](../../CONTRIBUTION.md) — checks to run, where tests live and
  how to write them.
- [RELEASE.md](../../RELEASE.md) — release procedure.

## Agent-only rules

- Work on every feature in a dedicated git branch and worktree, never on
  `master` or the shared `todo` branch, to avoid conflicts with other agents.
- Commit, tag and push only in that branch/worktree, and only when the user
  explicitly asks.
- Tests for an implementation you wrote are written by a separate agent. Do not
  write or edit your own tests.
- After the suites pass, get an independent review from a fresh agent with no
  implementation context.
- Never commit, tag or push until the user explicitly asks.
