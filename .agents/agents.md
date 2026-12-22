# Drarctl agents

Start here, then read the document for the task:

- [DEVELOPMENT.md](../../DEVELOPMENT.md) — Crystal conventions.
- [CONTRIBUTION.md](../../CONTRIBUTION.md) — checks to run, where tests live and
  how to write them.
- [RELEASE.md](../../RELEASE.md) — release procedure.

## Agent-only rules

- Work on every feature in a dedicated git branch and worktree, never on
  `master` or the shared `todo` branch, to avoid conflicts with other agents.
- Before starting work, check the current branch/worktree. If it is `master`,
  `todo`, or already occupied by another agent's task, stop and ask the user to
  create or switch to a dedicated worktree before proceeding. Never silently
  continue in a shared or foreign worktree.
- Commit, tag and push only in that branch/worktree, and only when the user
  explicitly asks.
- Tests for an implementation you wrote are written by a separate agent. Do not
  write or edit your own tests.
- In test assertions, write the expected value literally and never through a
  constant: `assert_equal "/api/notifications", server.calls.last.path`, not
  `assert_equal NOTIFICATIONS_PATH, server.calls.last.path`.
- After the suites pass, get an independent review from a fresh agent with no
  implementation context.
- Never commit, tag or push until the user explicitly asks.
