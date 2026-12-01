# Releasing

## Before You Begin

Ensure your local workstation is configured to be able to
[sign commits](https://docs.github.com/en/authentication/managing-commit-signature-verification/signing-commits).

## Local Release Preparation

### Checkout latest code

Make sure local and remote state are in sync:

```shell
git checkout master
git pull origin master
git push origin master
```

### Test

Make sure everything passes before the release:

```shell
rake fmt lint test build
./bin/drarctl version
```

There are a few extra checks worth doing by hand:

- `./bin/drarctl --help` lists every resource and action.
- `./bin/drarctl auth login --help` names the global flags.
- `./bin/drarctl help exit-codes` prints the exit code table.
- A read command answers a readable error against an unreachable API:

  ```shell
  DRAR_ACCESS_TOKEN=x ./bin/drarctl requests list --api-url=http://127.0.0.1:1
  ```

### Bump release

- Update [CHANGES.md](CHANGES.md):
  - Add a new version header at the top of the document, just after
    `## [Unreleased]`.
  - Update the link definitions at the bottom of the changelog.
- Bump `version` in [shard.yml](shard.yml).
- Bump `VERSION` in [src/drar/version.cr](src/drar/version.cr).

The two version strings must match: the `Rakefile` reads `VERSION` from
`src/drar/version.cr` to stamp the binary.

### Commit and tag

Create a signed release commit and an annotated, signed tag:

```shell
export RELEASE_VERSION=x.y.z
git add -A
git commit -S -m "Release v${RELEASE_VERSION}"
git tag -s "v${RELEASE_VERSION}" -m "Release v${RELEASE_VERSION}"
```

### Push

```shell
git push origin master --follow-tags
```

## Release

Create a new release on GitHub:

- Title should equal the tag name, for example `v0.1.3`.
- Description should be the matching section of [CHANGES.md](CHANGES.md).

With the GitHub CLI:

```shell
gh release create "v${RELEASE_VERSION}" \
  --title "v${RELEASE_VERSION}" \
  --notes-file /tmp/drarctl-release-notes.md
```

Write the release notes from the changelog section before running the command.

## Verify the published build

Build from the release tag in a clean checkout:

```shell
git clone --branch "v${RELEASE_VERSION}" git@github.com:volnov/drarctl.git /tmp/drarctl-release
cd /tmp/drarctl-release
shards install
rake build
./bin/drarctl version
```

The version line should start with `drarctl version ${RELEASE_VERSION}`.
