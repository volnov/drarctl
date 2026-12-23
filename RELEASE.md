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

Pushing the tag starts [the CI workflow](.github/workflows/ci.yml): it builds
and smoke tests every platform, publishes the container image to GHCR, and
creates or updates the GitHub release with the archives and `SHA256SUMS`.

The workflow creates the release with generated notes when none exists. To use
the changelog section instead, edit the release after it is created:

- Title should equal the tag name, for example `v0.1.3`.
- Description should be the matching section of [CHANGES.md](CHANGES.md).

With the GitHub CLI:

```shell
gh release edit "v${RELEASE_VERSION}" \
  --title "v${RELEASE_VERSION}" \
  --notes-file /tmp/drarctl-release-notes.md
```

Write the release notes from the changelog section before running the command.
Do not create the release before pushing the tag: `gh release create` would
create the tag at the default branch head instead of the release commit.

## Verify the published build

Download the release assets:

```shell
gh release download "v${RELEASE_VERSION}" --dir /tmp/drarctl-release
cd /tmp/drarctl-release
sha256sum -c SHA256SUMS
tar -xzf "drarctl_${RELEASE_VERSION}_linux_amd64.tar.gz"
./drarctl --version
```

The version line should start with `drarctl version ${RELEASE_VERSION}`.

Check the container too:

```shell
docker run --rm "ghcr.io/volnov/drarctl:${RELEASE_VERSION}" --version
```
