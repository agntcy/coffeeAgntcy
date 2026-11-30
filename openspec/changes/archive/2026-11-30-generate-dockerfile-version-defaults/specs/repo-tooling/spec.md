# Spec Delta

## ADDED Requirements

### Requirement: Dockerfile version defaults are generated from versions.sh
`docker/Dockerfile.ui` SHALL declare `ARG NODE_VERSION=<NODE_VERSION>` and
`docker/Dockerfile.python-agent` SHALL declare `ARG UV_VERSION=<UV_VERSION>`,
each before the first `FROM` and each with the value from
`scripts/lib/versions.sh`. A comment on the line above each `ARG` SHALL say
`# managed by task versions:sync`. A human SHALL edit only
`scripts/lib/versions.sh`. The default is a derived copy, like the image
digest. No compose file and no workflow SHALL pass a `NODE_VERSION` or
`UV_VERSION` build arg.

#### Scenario: An image is built without any setup
- **WHEN** a developer who has not sourced `scripts/env.sh` runs
  `docker compose build` or `docker build` for the UI image or a Python
  agent image
- **THEN** the build uses the pinned version from the Dockerfile default
  and does not fail for a missing variable

#### Scenario: A default disagrees with the pin
- **WHEN** an `ARG` default in either Dockerfile is not the matching
  value in `scripts/lib/versions.sh`
- **THEN** `task versions:check` fails and names the Dockerfile

#### Scenario: A compose service passes the build arg
- **WHEN** a compose build block passes `NODE_VERSION` or `UV_VERSION`
- **THEN** `task versions:check` fails and names the `build:` line,
  because the value would be a second copy

### Requirement: One generator syncs every derived copy of the Node and uv pins
`task versions:sync` SHALL rewrite every copy of `NODE_VERSION` and
`UV_VERSION` that cannot read `scripts/lib/versions.sh`: the `ARG`
defaults, the digest records and the `@sha256:` pins in the two
Dockerfiles, the frontend `engines.node` floors, and the Node sentences in
the docs. It SHALL change nothing and exit zero when every copy already
matches. It SHALL have a check mode that reports every copy that differs
from the pin and exits non-zero, without writing any file and without
network access. The check mode SHALL treat a digest record for a different
version than the pin as a difference.

#### Scenario: The pin is bumped
- **WHEN** `NODE_VERSION` or `UV_VERSION` changes and `task versions:sync`
  runs
- **THEN** every derived copy of that pin matches the new version

#### Scenario: Check mode finds a stale copy
- **WHEN** a pin is bumped and `task versions:sync` is not run, and check
  mode runs
- **THEN** it exits non-zero, names each stale file, and tells the reader
  to run `task versions:sync`, and no file changed

#### Scenario: Check mode runs offline
- **WHEN** check mode runs with no network access
- **THEN** it gives the same answer as with network access

## MODIFIED Requirements

### Requirement: Node installs use NODE_VERSION
Every install of Node.js in this repo SHALL take its version from
`NODE_VERSION` in `scripts/lib/versions.sh`. An install SHALL NOT carry
a second copy of that version, except a derived copy that
`task versions:sync` writes and `task versions:check` verifies. This
covers the local toolchain install, frontend CI, and the UI image
(`docker/Dockerfile.ui` and every build that uses it). An image or
workflow that does not install Node SHALL stay that way. If one of those
later gains a Node install, that install SHALL use `NODE_VERSION` too.

#### Scenario: Frontend CI sets up Node
- **WHEN** the frontend CI workflow sets up Node
- **THEN** the version it passes is `NODE_VERSION` read from
  `scripts/lib/versions.sh` during the job, and the workflow file does
  not contain a Node version literal

#### Scenario: The UI image is built
- **WHEN** the UI image is built locally or in CI
- **THEN** the Node base image tag is the `NODE_VERSION` default in
  `docker/Dockerfile.ui`, which equals the pin, and the build needs no
  build argument

#### Scenario: A Python agent image does not install Node
- **WHEN** `docker/Dockerfile.python-agent` is built
- **THEN** the image still has no Node install, and the build is not
  required to receive `NODE_VERSION`

#### Scenario: A new Node install names a different version
- **WHEN** a Dockerfile or workflow installs Node at a version other
  than `NODE_VERSION`
- **THEN** the standing Node version check fails and names that file

### Requirement: The Python agent image uses UV_VERSION
`docker/Dockerfile.python-agent` SHALL take its uv base image tag from
`UV_VERSION`, declared as `ARG UV_VERSION=<UV_VERSION>` before the first
`FROM`, where the default is the value in `scripts/lib/versions.sh`. The
image SHALL pin the digest of
`astral/uv:<UV_VERSION>-python3.13-trixie-slim`. The `python3.13` and
`trixie-slim` parts of the tag SHALL stay literals.

#### Scenario: The Python agent image is built
- **WHEN** a Python agent image is built locally or in CI
- **THEN** the uv tag is the `UV_VERSION` default in the Dockerfile,
  which equals the pin, and the build needs no build argument

#### Scenario: The uv digest is for a different version
- **WHEN** `UV_VERSION` changes and the committed uv image digest is
  still the digest recorded for the previous version
- **THEN** the standing version check fails, and a build that used the
  stale digest is not treated as satisfying the new pin

### Requirement: Renovate refreshes content pins with version bumps
When Renovate bumps a pinned version, the same pull request SHALL also
carry the refreshed content pin: `scripts/lib/checksums.txt` regenerated
for a `scripts/lib/versions.sh` bump, `package-lock.json` regenerated
for an openspec or renovate bump, the OpenSpec skill `generatedBy`
stamps regenerated for an openspec bump, and every derived copy of the
Node and uv pins (the Dockerfile `ARG` defaults, the image digests, the
`engines.node` floors, and the docs) when `NODE_VERSION` or `UV_VERSION`
changes. Those refreshes SHALL run via post-upgrade tasks limited to the
checksum generator, the npm lockfile generator, the OpenSpec skill
generator, and the `versions:sync` generator. Renovate's dockerfile
manager SHALL stay disabled for the Node and uv `FROM` lines in the two
Dockerfiles, so it does not open its own version bump from the `ARG`
default.

#### Scenario: Renovate bumps shellcheck
- **WHEN** Renovate opens a pull request changing `SHELLCHECK_VERSION`
- **THEN** that pull request also changes the shellcheck lines of
  `scripts/lib/checksums.txt`, and `task setup` succeeds on its branch

#### Scenario: Renovate bumps Node
- **WHEN** Renovate opens a pull request changing `NODE_VERSION`
- **THEN** that pull request also updates the Node tarball checksums,
  the UI image `ARG` default and digest, the frontend `engines.node`
  floors, and the docs that state the Node version, and
  `task versions:check` passes on its branch

#### Scenario: Renovate bumps openspec
- **WHEN** Renovate opens a pull request changing `OPENSPEC_VERSION`
- **THEN** that pull request also updates the npm lockfile and every
  OpenSpec skill `generatedBy` stamp, and `task versions:check` passes
  on its branch

#### Scenario: Renovate bumps uv
- **WHEN** Renovate opens a pull request changing `UV_VERSION`
- **THEN** that pull request also updates the uv tarball checksums, the
  Python agent image `ARG` default and digest, and
  `task versions:check` passes on its branch

#### Scenario: Renovate sees the ARG default
- **WHEN** Renovate scans `docker/Dockerfile.ui` or the `astral/uv` line
  of `docker/Dockerfile.python-agent`
- **THEN** it opens no pull request for the Node or uv version, because
  the dockerfile manager is disabled for those lines

### Requirement: The version check reads active lines and whole steps
`task versions:check` SHALL ignore full-line comments, SHALL read an
action's version input from the whole step that uses it, and SHALL check
each compose build block on its own. A comment SHALL NOT satisfy or
trigger a check. An `actions/setup-node` or `azure/setup-helm` step
whose version input is missing, is a literal, or is any expression other
than `${{ env.<PIN> }}` or `${{ steps.<id>.outputs.<name> }}` SHALL fail,
in any workflow and in any YAML form. A compose build block that passes
`NODE_VERSION` or `UV_VERSION`, in any form or with any value, SHALL
fail. An OpenSpec skill with no `generatedBy` stamp SHALL fail.

#### Scenario: A comment mentions the export
- **WHEN** a workflow contains a pin assignment only inside comment lines
- **THEN** the version check does not treat that comment as the
  assignment

#### Scenario: A setup-helm step is written as an inline mapping
- **WHEN** a workflow has a step written as one flow mapping that uses
  `azure/setup-helm` and sets `version` to `4.3.0`
- **THEN** the version check fails and names that file

#### Scenario: A compose service passes a version build arg
- **WHEN** a service in a compose file lists `NODE_VERSION` or
  `UV_VERSION` under `build:` args, as a map entry or a list item
- **THEN** the version check fails and names the service's `build:` line

#### Scenario: One compose service leaves out the build arg
- **WHEN** one service in a compose file builds
  `docker/Dockerfile.python-agent` and passes no `UV_VERSION` build arg,
  while no other service passes it either
- **THEN** the version check does not fail, because the Dockerfile default
  supplies the version

### Requirement: Digest generators refuse single-platform manifests
`scripts/tools/sync_versions.bash` SHALL record a digest only when the
final registry response has a manifest-list or OCI index content type,
and SHALL otherwise fail without changing any file.

#### Scenario: The registry returns a single-platform manifest
- **WHEN** the manifest response has a single-platform content type
- **THEN** the script exits non-zero and leaves the digest records,
  `ARG` defaults and Dockerfiles unchanged

### Requirement: versions:check covers every pin
`task versions:check` SHALL enforce the requirements in this change and
the Node pin requirements. It SHALL run as part of `task check:all`.

#### Scenario: Every pin agrees
- **WHEN** `task versions:check` runs and every install reads its pin,
  every derived copy matches that pin, and the generator's check mode
  finds no difference
- **THEN** the command exits zero
