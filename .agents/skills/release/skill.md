---
id: release
name: Release drarctl
description: Cut a signed drarctl release from RELEASE.md: verify, bump versions, tag, publish on GitHub and confirm the published build.
enabled: true
---

# Release drarctl

Use this skill when the user asks to cut a release of `drarctl`. Follow
[RELEASE.md](../../../RELEASE.md) for the canonical checklist; this skill is the
agent-facing procedure.

## 1. Preconditions

- Confirm the release version with the user, for example `0.2.0`. Do not guess
  whether the bump is major, minor or patch.
- Make sure signed commits are configured:
  `git config --get commit.gpgsign` and `git config --get user.signingkey`.
- Work from `master` with a clean tree. Stop if the tree has unrelated changes.
- Never commit, tag or push until the user explicitly asks.

```shell
git checkout master
git pull origin master
git status --short
```

## 2. Verify the release candidate

Run the full check and the build:

```shell
rake fmt lint test
rake build
./bin/drarctl version
```

`rake fmt` can rewrite files; re-check `git status` afterwards and include only
release-related changes. Then do the manual checks from `RELEASE.md`:

- `./bin/drarctl --help` lists every resource and action.
- `./bin/drarctl auth login --help` names the global flags.
- `./bin/drarctl help exit-codes` prints the exit code table.
- `DRAR_ACCESS_TOKEN=x ./bin/drarctl requests list --api-url=http://127.0.0.1:1`
  exits `1` with a readable "could not reach" message.

Do not continue while any check fails.

## 3. Bump the version

Keep these in step:

1. `CHANGES.md`: add a new version header immediately after `## [Unreleased]`,
   move the released entries under it, and update the link definitions at the
   bottom.
2. `shard.yml`: bump `version`.
3. `src/drar/version.cr`: bump `VERSION`.

The `Rakefile` reads `VERSION` from `src/drar/version.cr`, so the two version
strings must match.

Stage every release change and review the diff:

```shell
git add -A
git diff --cached
```

## 4. Create the signed commit and tag

```shell
export RELEASE_VERSION=x.y.z
git commit -S -m "Release v${RELEASE_VERSION}"
git tag -s "v${RELEASE_VERSION}" -m "Release v${RELEASE_VERSION}"
```

If the tag already exists, stop: never move or force-push a release tag.

## 5. Push

Only after the user has approved the commit and tag:

```shell
git push origin master --follow-tags
```

## 6. Publish the GitHub release

Copy the matching `CHANGES.md` section into a temporary notes file, then create
the release with the tag as its title:

```shell
gh release create "v${RELEASE_VERSION}" \
  --title "v${RELEASE_VERSION}" \
  --notes-file /tmp/drarctl-release-notes.md
```

Report the release URL to the user.

## 7. Verify the published build

Build the tag in a clean checkout:

```shell
git clone --branch "v${RELEASE_VERSION}" git@github.com:volnov/drarctl.git /tmp/drarctl-release
cd /tmp/drarctl-release
shards install
rake build
./bin/drarctl version
```

The output must start with `drarctl version ${RELEASE_VERSION}`. Report the
version line and any deviation to the user.

## Guardrails

- Follow `.agents/agents.md`: no commit, tag or push without the user's explicit
  permission.
- Never edit an existing release tag or release.
- Keep the CLI read-only apart from `auth login` and `auth logout`; a release
  must not add unrelated features.
- If tests, lint or the build fail, stop and report the failure instead of
  forcing the release.
