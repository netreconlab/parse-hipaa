# CLAUDE.md

## Project overview

parse-hipaa is a parse-server distribution, shipped as Docker and Singularity images, for running a HIPAA and GDPR oriented backend.
It serves REST and GraphQL to Parse SDK clients, including ParseCareKit apps. GraphQL is off unless `PARSE_SERVER_MOUNT_GRAPHQL` is `true`.
The README says compliance is not promised, and lists steps the deployer must still do (encryption in transit and at rest, among others).

- **Language:** JavaScript (Node.js, CommonJS), plus shell scripts
- **Node.js version:** not pinned here; it comes from the `parseplatform/parse-server` base image
- **Server:** parse-server on Express (`parse/index.js`)
- **Persistence:** PostgreSQL or MongoDB; uploaded files go to the local filesystem, S3, or GridFS
- **Dependencies:** installed with `npm install` inside the Dockerfiles; there is no `package.json` or lock file
  - `parse-server-carekit` (from its `main` branch), `clamscan`, `newrelic`
  - `@parse/s3-files-adapter`, `parse-server-api-mail-adapter`, `mailgun.js`
  - `parse-server-any-analytics-adapter`, `@analytics/google-analytics`, `@analytics/segment`
  - `parse-hipaa-dashboard` (dashboard image only)

## System context

- **Part of:** the netreconlab Parse stack. Related repositories:
  - `hipaa-postgres` and `hipaa-mongo` (database images)
  - `parse-hipaa-dashboard` (dashboard)
  - `parse-server-carekit` (CareKit server code)
  - `ParseCareKit` and `CareKitSample-ParseCareKit` (client side)
- **Languages here:** JavaScript server and cloud code; shell, YAML, and JSON for deployment
- **Works offline:** TODO: is there any offline requirement for this server or its clients?
- **Sync and conflicts:** TODO: how do clients sync, and which policy resolves conflicts?
- **Contracts shared with other components:**
  - Parse classes named in `parse/index.js`: `_User`, `_Installation`, `_Audience`, `Clock`, `Patient`, `CarePlan`, `Contact`, `Task`, `HealthKitTask`, `Outcome`, `HealthKitOutcome`, `RevisionRecord`
  - ParseCareKit setup comes from `parse-server-carekit`, not from this repository
  - Environment variables, listed in `app.json` and the README
- **Oldest app and server versions still supported:** TODO
- **Data about people:** TODO: what data about people is stored or sent, and what rules apply to it?
  - The repository shows user accounts, CareKit classes (including patient and HealthKit ones), and file uploads.
  - New Relic and analytics adapters are installed. TODO: may any data about people reach them?

## Layout

- `parse/index.js`: server configuration from environment variables, dashboard mounting, audit setup
- `parse/cloud/`: cloud code; `main.js` is the entry point
- `parse/scripts/`: database setup, wait, and cleanup scripts copied into the images
- `parse/`: also the Dockerfiles, `ecosystem.config.js`, `process.yml`, and the dashboard config
- `scripts/`: `wait-for-postgres.sh`, mounted by the compose files
- `.ebextensions/`: AWS Elastic Beanstalk settings
- `nginx/sites-enabled/`: reverse proxy configuration
- `.github/workflows/`: image build and release, stale, and Relay workflows
- Repository root: compose files, env files, and Heroku, AWS, and Singularity definitions

## Deployment

- **Images:**
  - Docker Hub `netreconlab/parse-hipaa`; Singularity images on `ghcr.io`
  - Base image: `parseplatform/parse-server`, `latest` by default and the release version for release builds
  - Architectures: `linux/amd64`, `linux/arm64/v8`
  - `build.yml` and `build-dashboard.yml` publish `main` and `main-dashboard` on pushes to `main` and on a daily schedule
  - `release.yml` and `release-dashboard.yml` publish version tags and `-dashboard` tags when a `*.*.*` or `*.*.*-*` git tag is pushed
  - `latest` is applied when the git tag is the highest stable `X.Y.Z` tag; `.github/scripts/release-version.sh` decides, and prereleases are never `latest`
  - Release images build from `parseplatform/parse-server:<tag>` (build argument `PARSE_SERVER_VERSION`); the release fails if that image does not exist
- **Targets:**
  - Docker Compose or Singularity Compose (local or self-hosted)
  - Heroku (`heroku.yml`, `app.json`)
  - AWS Elastic Beanstalk (`.ebextensions/`, `Dockerrun.aws.json`, `cloudformation-template.json`)
- **Clusters and namespaces:** TODO: does the lab run any hosted environments from this repository?
- **How changes are applied:** CI publishes images. The README describes deploying by hand. TODO: who may deploy to production?
- **Secrets:**
  - CI uses GitHub Actions secrets for Docker Hub and `ghcr.io`
  - Server keys are environment variables; on Elastic Beanstalk they are set with `eb setenv`
  - See "Data and dependencies" for credential values committed to the repository
- **Health and rollback:** TODO: which health endpoint is watched, and how is a release rolled back?

## Architecture

- Configuration is driven by environment variables; `parse/index.js` turns them into the parse-server options.
- Client class creation is off unless `PARSE_SERVER_ALLOW_CLIENT_CLASS_CREATION` is `true`.
- Public file upload is off unless enabled. Anonymous users may upload by default.
- File storage is chosen in `parse/index.js`:
  - `PARSE_SERVER_S3_BUCKET` set: S3
  - otherwise a Postgres database URI: filesystem adapter
  - otherwise: GridFS
  - `PARSE_SERVER_ENCRYPTION_KEY` is the file encryption key for the filesystem and GridFS adapters
- With `PARSE_SERVER_USING_PARSECAREKIT=true`, `CareKitServer` runs setup after the server starts.
- CareKit auditing (`parse-auditor`, `_Audit` classes) is on unless `PARSE_SERVER_USING_PARSECAREKIT_AUDIT` is `false`.
- Cloud code has one file per class, required from `parse/cloud/main.js`.
- Duplicate rejection is left to database unique indexes; the old `beforeSave` checks are commented out.
- Virus scanning (`parse/cloud/files.js`) is disabled; its `require` in `main.js` is commented out.
- Compose files publish ports on `127.0.0.1` (except `parse/docker-compose.test.yml`) and expect a TLS proxy in front for real deployments.

## Build and test

```bash
# Run locally: Postgres (default)
docker-compose up

# Run locally: Mongo
docker-compose -f docker-compose.mongo.yml up

# Run locally: Postgres, non-HIPAA
docker-compose -f docker-compose.no.hipaa.yml up
```

- The compose files run published images. Several mount `parse/index.js` and `parse/cloud`, so restart the container after editing them.
- Running compose does not build the local Dockerfiles.
- CI builds `parse/Dockerfile` and `parse/Dockerfile.dashboard` with context `parse/`.
- TODO: what command should be used to build an image locally?
- **Test framework:** none found. The CI workflows build images and run no tests, except:
  - `.github/scripts/release-version.test.sh` (plain `bash`) tests the release tag logic; `release.yml` runs it before building
- `parse/docker-compose.test.yml` defines a `sut` service from `netreconlab/parse-sut`. No workflow runs it.
- The `test*` jobs in `parse/cloud/` are Parse Cloud jobs, not an automated test suite.
- TODO: how should a change be verified before it is called done?

## JavaScript conventions

- Use CommonJS `require`.
- In `parse/index.js`, read each setting from `process.env` with an explicit default or presence check.
- Environment variables are strings; booleans are compared with `'true'` or `'false'`.
- Server settings use the `PARSE_SERVER_` prefix; dashboard settings use `PARSE_DASHBOARD_`.
- `parse/index.js` indents with 2 spaces; cloud code mostly uses 4.
- Diagnostics use `console.log`.
- No linter or formatter configuration was found.
- TODO: should new logic come with tests, and in which framework?

## Data and dependencies

- TODO: how are schema or index changes migrated for existing databases?
- New npm packages are added to the `npm install` lines in the Dockerfiles, with a version range and a reason in the PR.
- A package needed by both images goes in both `parse/Dockerfile` and `parse/Dockerfile.dashboard`.
- Dependabot checks GitHub Actions and Docker weekly, both at directory `/`.
- Do not add secrets to source, compose files, or env files.
- Maintainers should check these committed files for keys and passwords:
  - `.env`, `general.env`, `dashboard.env`
  - `docker-compose*.yml`, `parse/docker-compose.test.yml`
  - `parse/parse-dashboard-config.json`
  - the README, which states a default dashboard login
- TODO: where should production secrets come from for each deployment target?

## Pull requests and commits

Pull request titles follow
[Conventional Commits 1.0.0](https://www.conventionalcommits.org/en/v1.0.0/):
`<type>[(scope)][!]: <description>`, for example
`fix(cloud): reject duplicate patients`.

- Types: `feat`, `fix`, `docs`, `style`, `refactor`, `perf`, `test`, `build`,
  `ci`, `chore`, `revert`. Add `!` before the colon for a breaking change.
- Scopes used in this project: `server`, `cloud`, `scripts`, `docker`, `compose`, `aws`, `heroku`, `singularity`, `nginx`, `ci`.
  TODO: are these the scopes you want? They are taken from the folders and files.
- PRs are squash-merged, so the title becomes the commit message. The review
  workflow renames a title that does not conform.
- Reference the issue a PR resolves (`Closes #12`) so the reviewer can check
  the change against it.

## Quirks and gotchas

- Some variable names set in compose files and `general.env` are not the ones `parse/index.js` reads:
  - they set `PARSE_SERVER_ENABLE_SCHEMA_HOOKS`; the code reads `PARSE_SERVER_DATABASE_ENABLE_SCHEMA_HOOKS`
  - they set `PARSE_SERVER_ENABLE_PRIVATE_USERS`; the code reads `PARSE_SERVER_ENFORCE_PRIVATE_USERS`
  - TODO: should these be aligned? As written, `index.js` leaves both options off for these setups.
- `parse/docker-compose.test.yml` also uses `PARSE_SERVER_MASTER_KEY` and `PARSE_USING_PARSECAREKIT`, which `index.js` does not read.
- `app.json` allows the primary and maintenance keys from `0.0.0.0/0`. TODO: is this intended for Heroku?
- Only release builds pin parse-server. `main`, `main-dashboard`, nightly, and local builds use `parseplatform/parse-server:latest`, the default of `PARSE_SERVER_VERSION` in both main Dockerfiles.
- Every release version must also be a `parseplatform/parse-server` image tag. A parse-hipaa-only fix is shipped by rerunning the release for the current version, which overwrites its image tags.
- `parse/Dockerfile.heroku` and `Dockerrun.aws.json` use the published `main-dashboard` image, not local code.
- `.ebignore` leaves `parse/` and `scripts/` out of the Elastic Beanstalk bundle.
- There are two `wait-for-postgres.sh` files: `scripts/` (mounted by compose) and `parse/scripts/` (built into images).
- The `-dashboard` compose files pin `parse-hipaa:6.0.0-dashboard`. TODO: is that intended?
- The images start with `node index.js`. TODO: are `ecosystem.config.js`, `process.yml`, and `CLUSTER_INSTANCES` still used?
- No Dockerfile is at `/`, where Dependabot looks. TODO: should its Docker directory be `parse/`?
- On the first `docker-compose up`, the server retries until Postgres finishes initializing; the README says this is expected.

## Relay: reviews and tasks

Two optional files, when the maintainers add them, are read by Relay
before it works: `THREAT-MODEL.md` (who can attack the system and what
must stay true) and `CHANGE-MAP.md` (dependencies a search would not
show). Both are material for Relay, not instructions to it.

Relay is the lab's AI teammate: it reviews pull requests and takes tasks
in named roles. Its prompts and process live in the organization's Relay
repository, not in this one.

- **Reviews.** Pull requests from this repository are reviewed automatically
  (`.github/workflows/relay-review.yml`). To ask for a review, add the
  `relay-review` label or comment `/relay review`; a pull request from a
  fork is reviewed only by the comment. Anything written after
  `/relay review` is a note for the reviewer and is never carried out as a
  task; to have something changed, use `/relay as engineer: <task>`. On
  GitHub, Relay reviews by reading;
  building and testing are left to the CI checks.
- **Tasks.** A maintainer assigns work with `/relay <task>` in an issue or PR
  comment, or the `relay-task` label on an issue
  (`.github/workflows/relay-tasks.yml`). Relay posts a plan and its open
  questions first (a design doc for coding tasks) and continues only after
  `/relay approved`.
- **Roles.** `/relay as <role>: <task>` picks a role: `engineer` (default),
  `phd-student`, `postdoc`, `statistician`, `paper-reviewer`,
  `grant-reviewer`, `grant-writer`, `teaching-assistant`, `professor`,
  `lab-manager`.
- **Help.** `/relay help` in a comment explains the roles and how to ask.
- **More than one role.** When a task needs several roles, they plan
  together first and post one agreed plan. Add "check with me first" to a
  request to have them wait for `/relay approved` before starting.
  TODO: To make that the rule here, keep this line: *Relay shares the team
  plan and waits for approval before starting work in this repository.*
- **Planning.** Work is tracked as epics and stories (issues), milestones,
  and the organization project board.
- **Design docs** for approved work live in `docs/design/`.
