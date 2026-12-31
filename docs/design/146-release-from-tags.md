# Release images from tag versions only

**Status:** Approved (2026-12-31) · **Issue:** #146 · **Discussion:** #147 · **Size:** M
**Stories:** #148 (`latest` from tags), #149 (base image follows the version), #150 (automatic release)

## Problem

Publishing a release that should become `latest` took a commit to
`.github/workflows/release.yml` (for example 4a9e5b0, `LATEST: '9.11.0'` →
`'9.12.0'`) before the tag was pushed. The version was entered twice, in the
tag and in the workflow. If the two disagreed, `latest` silently stayed on the
previous release on Docker Hub and `ghcr.io`. Also, versioned images did not
contain the parse-server version their tag names: both Dockerfiles built from
`parseplatform/parse-server:latest`, although the README says the version
numbers match parse-server.

## Goals and non-goals

Goals:

- `latest` is decided from the git tags alone. No version number is stored in
  any workflow.
- Image `X.Y.Z` (and `X.Y.Z-dashboard`) is built from
  `parseplatform/parse-server:X.Y.Z`.
- When parse-server publishes a new stable release, parse-hipaa builds and
  tags the matching release after one approval.

Non-goals:

- Changing `build.yml` / `build-dashboard.yml` (`main`, `main-dashboard`,
  nightly stay on parse-server `latest`).
- A `latest-dashboard` tag.
- Automating alpha and beta releases.
- A versioning scheme for parse-hipaa-only releases between parse-server
  versions.

## Design

### 1. Decide `latest` from tags (#148)

`.github/scripts/release-version.sh <version>` reads tag names on standard
input and prints `version=<version>` and `latest=<true|false>`.

- The version must match `^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?$`, or the
  script exits 1 before anything is built.
- `latest` is true only when the version is a stable `X.Y.Z` and no stable
  tag is higher by `sort -V`. The version itself need not be tagged yet (the
  automated path builds before tagging). Prereleases are never `latest`. An
  older-line patch (`8.6.124` after `9.12.0`) does not move `latest` back. A
  rerun gives the same answer.
- `release.yml` job `docker` reads tags with `git ls-remote --tags --refs
  origin` (works with the shallow checkout) and runs the script to validate
  the version. One metadata step and one build step replace the duplicated
  pairs, and push only the version tag:

  ```yaml
  tags: type=raw,value=${{ steps.version.outputs.version }}
  flavor: latest=false
  labels: org.opencontainers.image.version=${{ steps.version.outputs.version }}
  ```

- After the build, step `Tag latest` reads the tags again and runs the script
  again. Only if it still prints `latest=true` does it point `latest` at the
  version with `docker buildx imagetools create --tag <image>:latest
  <image>:<version>`, which copies the pushed manifest list. The job exports
  `version` and this second `latest` as outputs. Deciding after the build
  closes a race: each version has its own concurrency group, so a run for
  `9.12.0` can finish after a run for `9.13.0` started. Deciding at the start,
  both runs would answer `true`, and whichever push ended last would own
  `latest`. Deciding at the end, the `9.12.0` run sees tag `9.13.0` and leaves
  `latest` alone. The newer run's tag exists before that run starts, and its
  build takes minutes, so its `latest` push lands after any older run's.
- Job `singularity` takes `TAG` from `needs.docker.outputs.version` and pushes
  `:latest` only when `needs.docker.outputs.latest == 'true'`. That answer
  comes from after the Docker build, so the same ordering holds for
  `ghcr.io`.
- `env.LATEST` is deleted.
- The version reaches shell only through `env:`, never through `${{ }}` in a
  `run:` script.
- `release.yml` runs `.github/scripts/release-version.test.sh` before resolving
  the version, so a broken script fails the release before anything is pushed.
- Concurrency groups become `release-<version>` and
  `release-dashboard-<version>`. Under `workflow_call` (story #150),
  `github.workflow` is the caller's name, so the old group would put both
  called workflows in one group and `cancel-in-progress` would cancel one.

### 2. Base image follows the version (#149)

```dockerfile
ARG PARSE_SERVER_VERSION=latest
FROM parseplatform/parse-server:${PARSE_SERVER_VERSION} AS build
...
FROM parseplatform/parse-server:${PARSE_SERVER_VERSION} AS release
```

Both release workflows pass `build-args: PARSE_SERVER_VERSION=<version>`.
Every other build keeps the `latest` default. If
`parseplatform/parse-server:<version>` does not exist, the build fails; there
is no fallback to `latest`.

### 3. Reusable release workflows (#150)

`release.yml` and `release-dashboard.yml` gain a `workflow_call` trigger with
inputs `version` and `ref` (commit SHA to build), next to `push: tags`.
Checkout uses `ref: ${{ inputs.ref || github.ref }}`; the version is
`inputs.version || github.ref_name`.

### 4. Automation (#150, `.github/workflows/auto-release.yml`)

Triggers: daily `schedule` (two hours after the `19 17 * * *` build) and
`workflow_dispatch` with an optional `version`.

1. Job `check` (`contents: read`) lists parse-server releases with
   `gh api repos/parse-community/parse-server/releases`, keeps the highest
   stable `X.Y.Z` by `sort -V` (not `releases/latest`, which picks by date),
   and continues only when it is above the highest stable parse-hipaa tag and
   `parseplatform/parse-server:<version>` exists. It records `ref` = the
   current `main` SHA.
2. Jobs `release` and `release-dashboard` call the reusable workflows with
   `version`, `ref`, and `secrets: inherit`.
3. Job `publish` (`contents: write`, `environment: release`) needs both and
   runs `gh release create <version> --target <ref> --generate-notes`, which
   creates the tag.

<details>
<summary>Diagram: automated release sequence</summary>

```mermaid
sequenceDiagram
    participant S as auto-release (schedule)
    participant PS as parse-server releases
    participant R as release.yml / release-dashboard.yml
    participant E as environment "release"
    participant GH as GitHub release + tag
    S->>PS: highest stable X.Y.Z
    S->>S: compare with highest parse-hipaa tag, check image exists
    S->>R: workflow_call(version, ref)
    R->>R: build and push images (latest from tags)
    S->>E: publish job waits for a maintainer
    E-->>S: approved
    S->>GH: gh release create X.Y.Z --target ref
```

</details>

Images are built before the tag exists. If a build fails, no tag is created
and the next run retries. If `publish` fails after the images were pushed,
the next run rebuilds and overwrites the same image tags and retries. Every
step can run twice safely.

The manual path stays: create a release (or push a tag) `X.Y.Z` on `main`.

## Decisions (open questions, answered 2026-12-31)

1. Automated releases wait for a maintainer's approval through GitHub
   environment `release` with required reviewers. The environment must exist
   before #150 merges: a job naming a missing environment makes GitHub create
   it with no protection.
2. A release fails when `parseplatform/parse-server:<version>` does not
   exist. No fallback.
3. Automation follows only stable versions above the newest parse-hipaa tag.
4. A parse-hipaa-only fix is shipped by pointing tag `X.Y.Z` at the fixed
   commit (delete the tag and push it again), which starts a new release run
   and overwrites `X.Y.Z` on Docker Hub. Re-running an old run rebuilds the
   commit the tag pointed to then; it picks up only a newer base image and npm
   dependencies, not commits to this repository.
5. Automated releases use `gh release create --generate-notes` and link the
   parse-server release notes.
6. `latest-dashboard` stays out of scope.
7. If Relay's app cannot push under `.github/workflows/`, the workflow change
   is posted as a patch for a maintainer to commit.

## Failure behavior

- parse-server API or Docker Hub unreachable, or image not yet published:
  `check` exits without releasing; the next run picks it up.
- Build fails: no tag and no release; GitHub emails a notice; the next run
  retries.
- A person and the scheduler releasing the same version at once: the
  version-keyed concurrency groups serialize them, and the second
  `gh release create` fails with "already exists".
- Two versions released at once (a backport and a new release): the run for
  the lower version checks the tags again after its build and does not take
  `latest` (section 1). Known gap for #150: an automated release builds
  before its tag exists and `publish` waits for approval. While it waits, a
  manual release of a lower version does not see the new version and can
  take `latest`. #150 must close this before it merges, by having `publish`
  run the same `Tag latest` check after it creates the tag.

## Impact

- Image names and tag formats do not change. Versioned images now contain the
  parse-server version they name. Images already pushed do not change.
- No new secrets or dependencies. Only `publish` gets `contents: write`. The
  version from a third-party API is pattern-checked and passed through `env`.
- No data about people is involved.

## Test plan

- #148: `.github/scripts/release-version.test.sh` covers highest stable,
  untagged version, older line, lower version, numeric ordering, prereleases,
  non-release tags, no tags, rerun, and rejected version strings. Then a real
  release of `9.12.0`: Docker Hub and `ghcr.io` show `9.12.0` and `latest`.
- #149: `build.yml` on the pull request still builds with the default. After
  the release, the `9.12.0` image runs parse-server `9.12.0`.
- #150: dispatch with an already-tagged version exits without releasing; a
  dispatch with no version releases only if parse-server is ahead. A person
  watches the first real run.

## Rollout

1. Merge #148 and #149, then create release `9.12.0` the usual way, with no
   bump commit. That release is the end-to-end check.
2. A maintainer creates environment `release` with required reviewers.
3. Merge #150.

Undo: reverting the pull requests restores the old workflows. Images already
pushed stay as they are.
