## MODIFIED Requirements

### Requirement: Renovate refreshes content pins with version bumps
When Renovate bumps a pinned version, the same pull request SHALL also
carry the refreshed content pin: `scripts/lib/sigstore/requirements.txt`
regenerated for a `SIGSTORE_VERSION` bump, `scripts/lib/checksums.txt`
regenerated for a `scripts/lib/versions.sh` bump, `package-lock.json`
regenerated for an openspec or renovate bump, the OpenSpec skill
`generatedBy` stamps regenerated for an openspec bump, and every derived
copy of the Node and uv pins (the Dockerfile `ARG` defaults, the image
digests, the `engines.node` floors, and the docs) when `NODE_VERSION` or
`UV_VERSION` changes. Those refreshes SHALL run via post-upgrade tasks
limited to the sigstore lock generator, the checksum generator, the npm
lockfile generator, the OpenSpec skill generator, and the `versions:sync`
generator, with the sigstore lock first because the checksum generator
installs the verifier from it. Renovate's dockerfile manager SHALL stay
disabled for the Node and uv `FROM` lines in the two Dockerfiles, so it
does not open its own version bump from the `ARG` default.
A Renovate bump of `DIR_MCP_VERSION` SHALL propose only plain
`<major>.<minor>.<patch>` releases and SHALL NOT propose a release with a
`-mcp.<build>` suffix, because the generated digest record and the image
copies read only a plain version.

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

#### Scenario: Renovate bumps SIGSTORE_VERSION
- **WHEN** Renovate opens a pull request changing `SIGSTORE_VERSION`
- **THEN** that pull request also changes `scripts/lib/sigstore/requirements.txt`,
  and `task tools:checksums` succeeds on its branch

#### Scenario: A newer plain release of dir-mcp is published
- **WHEN** `agntcy/dir-mcp` publishes `v1.4.0` while `DIR_MCP_VERSION` is
  `1.3.9`
- **THEN** Renovate proposes `1.4.0` for `DIR_MCP_VERSION`

#### Scenario: A release with a build suffix is published
- **WHEN** `agntcy/dir-mcp` publishes `v1.4.0-mcp.1`
- **THEN** Renovate does not propose it for `DIR_MCP_VERSION`

#### Scenario: The older plain release of the pinned version exists
- **WHEN** `DIR_MCP_VERSION` is `1.3.9` and `v1.3.8` exists
- **THEN** Renovate does not propose `1.3.8`

## ADDED Requirements

### Requirement: The generator refuses a dir-mcp pin it cannot read back
`task versions:sync`, in write and check mode, SHALL fail before it writes
any file when `DIR_MCP_VERSION` is not a plain
`<major>.<minor>.<patch>` version, and the error SHALL name the pin and say
that a `-mcp.<build>` suffix is not supported.

#### Scenario: The pin carries a build suffix
- **WHEN** `DIR_MCP_VERSION` is `1.4.0-mcp.1` and `task versions:sync` runs
- **THEN** it exits non-zero, names `DIR_MCP_VERSION`, and no file changes,
  including the Node and uv copies

#### Scenario: Check mode sees the same pin
- **WHEN** `DIR_MCP_VERSION` is `1.4.0-mcp.1` and check mode runs
- **THEN** it exits non-zero with the same error and no file changes

### Requirement: A literal dir-mcp pin outside versions.sh fails the check
`task versions:check` SHALL fail when a Dockerfile, workflow or script other
than `scripts/lib/versions.sh` assigns `DIR_MCP_VERSION` a literal version,
except the generated `ARG DIR_MCP_VERSION=<pin>` default that has the
`# managed by task versions:sync` comment directly above it.

#### Scenario: Another Dockerfile assigns the pin
- **WHEN** a Dockerfile other than `docker/Dockerfile.python-agent` contains
  `ARG DIR_MCP_VERSION=1.3.9`
- **THEN** `task versions:check` fails and names that file

#### Scenario: The generated default is present
- **WHEN** `docker/Dockerfile.python-agent` has the generated default under
  its marker comment
- **THEN** `task versions:check` does not fail for it
