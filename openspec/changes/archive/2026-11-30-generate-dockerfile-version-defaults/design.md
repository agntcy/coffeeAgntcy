# Design

## Context

See proposal.md for why. Today `docker/Dockerfile.ui` and
`docker/Dockerfile.python-agent` declare `ARG NODE_VERSION` and
`ARG UV_VERSION` with no default, and the version reaches them through
four paths: the compose `${VAR:?...}` build args, `docker-build-reusable.yaml`,
`test-reusable.yaml` (a `GITHUB_ENV` export for the integration tests),
and `scripts/env.sh`.

The derived copies of the Node and uv pins are rewritten by two scripts,
`scripts/tools/update_node_version.bash` (digest record, `@sha256:`,
`engines.node` floors, doc sentences) and
`scripts/tools/update_uv_image.bash` (digest record, `@sha256:`). Renovate
runs both as `postUpgradeTasks` in the Toolchain rule, listed in
`fileFilters` and allowed by the regex in `RENOVATE_ALLOWED_COMMANDS`
(`.github/workflows/renovate.yaml`). Both exit without network when the
digest record already names the pinned version.

`task versions:check` reads those copies through `check_node` and
`check_uv`, and enforces the build-arg path through `check_compose_args`,
`check_ui_callers` and `check_pytest_pins`.

No Helm chart under `coffeeAGNTCY/` states a Node or uv version.

## Goals / Non-Goals

**Goals:**

- `versions.sh` stays the only file a human edits for these pins.
- A plain `docker compose build` or `docker build` works with no
  sourcing, and `down` and `ps` never fail for a missing variable.
- A forgotten bump fails CI, never passes silently.
- The check cannot disagree with the generator, and needs no network.

**Non-Goals:**

- Folding `update_checksums.bash`, `update_npm_lock.bash` or
  `update_openspec_skills.bash` into the new generator. They have other
  inputs and other triggers.
- Removing `scripts/env.sh`. It still puts `.tools/bin`,
  `.tools/node/bin` and `.tools/bats/bin` on `PATH`.
- Generating anything for the other pins. They already read
  `versions.sh`.
- Making `--build-arg` unusable. A developer can still override the
  default on purpose for a one-off build. Only committed files are
  checked.

## Decisions

### 1. The ARG default is a derived copy, marked on its own line

`ARG NODE_VERSION=<pin>` and `ARG UV_VERSION=<pin>` stay before the first
`FROM`, so the `FROM` line can read them. The marker is
`# managed by task versions:sync` on the line above each `ARG`.

The marker cannot sit at the end of the `ARG` line. Dockerfile comments
are only recognised at the start of a line, so
`ARG NODE_VERSION=26.13.1 # managed ...` parses `#` and `managed` as more
`ARG` names. The generator finds the `ARG` by name, not by the marker, and
the check also requires the marker line to exist.

Alternative considered: keep the no-default `ARG` and the `${VAR:?}`
guards. Rejected. That is the setup that breaks `down` and `ps` and made
the consolidation a breaking change.

Alternative considered: make the Dockerfile the source. Rejected. The
local toolchain, frontend CI and the `setup-uv` input all need the value
outside Docker, so the source must be a neutral file, and that is
`versions.sh`.

### 2. One generator, `scripts/tools/sync_versions.bash`

`task versions:sync` runs one script that holds the logic of the two
update scripts: the manifest-list digest fetch and its content-type guard,
the digest records, the `@sha256:` rewrite, the `engines.node` rewrite, the
doc sentence rewrite, and the new `ARG` default rewrite. Both old scripts
and their bats tests are removed, along with `tools:sync-node` and
`tools:sync-uv`. The `NODE_IMAGE_DIGEST` and `UV_IMAGE_DIGEST` overrides
that the tests and offline use rely on are kept.

Alternative considered: a thin wrapper that calls the two existing
scripts. Not chosen: the scripts have no other caller once Renovate and
the tasks point at `versions:sync`, so keeping them as separate files only
leaves two copies of the fetch and rewrite code. The merge into one
script was chosen explicitly after comparing it with a shared library. The
cost is porting their bats tests, which is the largest task.

### 3. Check mode is offline and writes nothing

`sync_versions.bash --check` computes the expected contents of every
derived file into a temp directory and compares them with the committed
files. It never writes to the repo and never calls the network. For the
digest it uses the committed record: when the record names a different
version than the pin, that is itself a reported difference, because the
right digest cannot be known offline. It prints each differing file and
`run task versions:sync`.

`check_versions.bash` runs the generator in check mode instead of keeping
its own per-file logic for the copies the generator writes. It keeps the
checks the generator does not own: workflow `setup-node`, `setup-uv` and
`setup-helm` inputs, the install shapes, the npm lockfile, the OpenSpec
stamps, the checksums, and "a compose build block passes neither arg".

Alternative considered: run the generator and `git diff --exit-code`.
Rejected. When the record is stale the generator fetches a digest, so the
check would need the network and would be flaky in CI. `git diff` also
fails on any uncommitted local edit, so a developer's work in progress
would fail the check for the wrong reason.

### 4. Renovate runs `versions:sync` and keeps the dockerfile-manager rules

In `renovate.json`, the Toolchain `postUpgradeTasks` replace
`update_node_version.bash` and `update_uv_image.bash` with
`scripts/tools/sync_versions.bash`, and `fileFilters` keep every file it
can touch plus the two `ARG` lines' files, which are already listed.
`RENOVATE_ALLOWED_COMMANDS` changes from
`update_(checksums|npm_lock|openspec_skills|node_version|uv_image)` to
`update_(checksums|npm_lock|openspec_skills)` plus `sync_versions`.

The two rules that disable the dockerfile manager for
`docker/Dockerfile.ui` and for the `astral/uv` line of
`docker/Dockerfile.python-agent` stay, and matter more than before. With
a default on the `ARG`, Renovate resolves the `FROM` line to a real tag
and would open its own Node or uv bump, outside the `versions.sh` bump.
Their descriptions are reworded: the reason is now that the `ARG` default
is generated, not that the `ARG` is empty.

### 5. The build-arg paths are removed

Compose files drop the `NODE_VERSION` and `UV_VERSION` build args and the
`${VAR:?}` guards. `docker-build-reusable.yaml` drops the step that
sources `versions.sh` and appends the build arg. `test-reusable.yaml`
drops the `GITHUB_ENV` export for the two pins and keeps the
`setup-uv` step reading `UV_VERSION` from a step output.

`scripts/env.sh` keeps its `PATH` export and stops exporting the two
pins. Its bats test for the export is replaced by a test that it does not
export them.

`check_compose_args`, `check_ui_callers` and `check_pytest_pins` are
removed. In their place `check_versions.bash` fails a compose build block
that passes either arg, since a value there would be a second copy.

### 6. Docs

The "Breaking for local image builds" section of
`pr-node-version-consolidation.md` is dropped. The docs that tell the
reader to `source scripts/env.sh` before an image build keep that line
only where it is still needed for `PATH`.

## Risks / Trade-offs

- The version appears literally in two Dockerfiles, so a hand edit can
  drift. [Risk] → `versions:check` fails it in CI through the offline
  check, the same guard the `@sha256:` digests already have.
- A developer passes `--build-arg NODE_VERSION=...` and gets an image that
  differs from the pin. [Risk] → Accepted. It is an explicit override for
  a one-off build and nothing committed carries it.
- Renovate could rewrite the `FROM` line or open a bump from the default.
  [Risk] → The dockerfile-manager disable rules stay. The check still fails
  a `FROM` line that is a numeric tag.
- Porting the two scripts can lose a behaviour, such as the content-type
  guard or the offline short-circuit. [Risk] → Port the bats tests with
  the logic and require them to pass before the old scripts are deleted.
- The new generator is a shared dependency of Renovate. If its path or
  name is wrong in `RENOVATE_ALLOWED_COMMANDS`, the post-upgrade step does
  not run and a Renovate PR arrives stale. [Risk] → The check fails that
  PR through the offline check, so it is visible, and the allowlist change
  is its own task with a test.
- Archived changes and the main spec still say a build SHALL fail without
  the arg. [Risk] → The spec delta reverses it, and archiving this change
  updates the main spec. Do not archive until the PR merges.

## Migration Plan

1. Land the generator with `--check` and its tests, with the old scripts
   still in place.
2. Switch Renovate, `Taskfile.yaml` and the docs to `versions:sync`, then
   delete the old scripts and tests.
3. Add the `ARG` defaults and markers, run `task versions:sync`, and
   confirm `task versions:check` passes.
4. Remove the compose build args, the `${VAR:?}` guards, the workflow
   steps and the `env.sh` export, then remove the three checks and add the
   compose build-arg check.

Rollback is reverting the PR. Reverting only the Dockerfiles while the
compose files still lack the args leaves the `ARG` empty, so the revert
must include the compose files and the workflows together.
