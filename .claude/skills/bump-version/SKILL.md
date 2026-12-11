---
name: bump-version
description: Bump the package version in package.json, every skills/*/SKILL.md and CHANGELOG.md, and create a release branch. Load before starting any release or version-increment work.
metadata:
  internal: true
---

# bump-version

Run `node scripts/bump-version.mjs <type>` from the repo root to increment the version and create a release branch.

## Arguments

| Argument | Effect |
| --- | --- |
| `patch` | 1.2.3 → 1.2.4 |
| `minor` | 1.2.3 → 1.3.0 |
| `major` | 1.2.3 → 2.0.0 |
| `X.Y.Z` | Set an explicit version |

## What it changes

| File | What changes |
| --- | --- |
| `package.json` | `version` field |
| `skills/*/SKILL.md` | `metadata.version` in each skill's frontmatter |
| `CHANGELOG.md` | Adds a `## X.Y.Z` stub, with a `<!-- TODO: add release notes -->` placeholder, above the newest released version (below `## Unreleased`) |

It also creates and checks out a `release/vX.Y.Z` branch from the current commit. To bump an existing pull request instead, run it on that PR's branch, commit on the release branch, then switch back and `git merge --ff-only release/vX.Y.Z` and delete the release branch.

The script refuses to run with uncommitted changes in the working tree.

## After running

1. In `CHANGELOG.md`, move the bullets under `## Unreleased` into the new `## X.Y.Z` section, replacing the `<!-- TODO: add release notes -->` placeholder, and remove the empty `## Unreleased` heading. The release workflow takes its notes from the `## X.Y.Z` section only.
2. Run `npm test` to verify the package, every skill and the changelog agree on the version.
3. `git add package.json skills/*/SKILL.md CHANGELOG.md`
4. Commit with the message `Bump version to X.Y.Z`.
5. Push and open a PR.
