## ADDED Requirements

### Requirement: The dir-mcp image copies are generated from versions.sh
Every copy of the dir-mcp image tag SHALL be derived from `DIR_MCP_VERSION`
in `scripts/lib/versions.sh`, which a human edits. The copies are the
`ARG DIR_MCP_VERSION` default and the dir-mcp `FROM` line in
`docker/Dockerfile.python-agent`, and the `dir-mcp-server` `image:` line in
the lungo and recruiter compose files. Each carries a
`# managed by task versions:sync` comment on the line above it.

#### Scenario: The Dockerfile reads the default
- **WHEN** `docker/Dockerfile.python-agent` is read
- **THEN** `ARG DIR_MCP_VERSION` is declared before the first `FROM`, and the
  dir-mcp `FROM` uses `${DIR_MCP_VERSION}` as its tag

#### Scenario: A compose file pins the image
- **WHEN** a compose file is read
- **THEN** the `dir-mcp-server` `image:` line is the literal
  `ghcr.io/agntcy/dir-mcp:<DIR_MCP_VERSION>@sha256:<digest>`, and no compose
  file or workflow passes a `DIR_MCP_VERSION` build arg

#### Scenario: The pin is bumped
- **WHEN** `DIR_MCP_VERSION` changes and `task versions:sync` runs
- **THEN** the Dockerfile `ARG` default and both compose `image:` lines name
  the new version

#### Scenario: A compose service is started without setup
- **WHEN** a developer who has not sourced `scripts/env.sh` runs
  `docker compose up` for a service that uses the dir-mcp image
- **THEN** the image is the pinned tag and digest from the compose file, and
  the run does not fail for a missing variable

#### Scenario: A copy disagrees with the pin
- **WHEN** a Dockerfile default or a compose `image:` line is not the value
  derived from the pin
- **THEN** `task versions:check` fails and names the file

### Requirement: The dir-mcp image digest is recorded for the pinned version
The digest in the Dockerfile `FROM` line and in each compose `image:` line
SHALL be the index digest of `ghcr.io/agntcy/dir-mcp:<DIR_MCP_VERSION>`, and
`scripts/lib/dir-mcp-image.txt` SHALL record that version and digest.

#### Scenario: The digest record is for a different version
- **WHEN** `DIR_MCP_VERSION` changes and the committed record still names the
  previous version
- **THEN** the standing version check fails, and the stale digest is not
  treated as satisfying the new pin

### Requirement: The docs do not state the dir-mcp image tag
No Markdown document SHALL name `ghcr.io/agntcy/dir-mcp:` followed by a
version, so that a doc is never a second copy of the pin. `CHANGELOG.md`,
which records released tags, and the OpenSpec documents are exempt.

#### Scenario: A doc states the image tag
- **WHEN** a doc other than the exempt ones names `ghcr.io/agntcy/dir-mcp:`
  followed by a version
- **THEN** `task versions:check` fails and names the doc

#### Scenario: The changelog records a released tag
- **WHEN** `CHANGELOG.md` names a released dir-mcp image tag
- **THEN** `task versions:check` does not fail for it

### Requirement: One generator syncs the dir-mcp image pins with the Node and uv pins
`task versions:sync` SHALL rewrite the dir-mcp image pins named in the
previous requirement in the same run as the Node and uv copies. It SHALL
change nothing and exit zero when every copy already matches. Its check mode
SHALL report every dir-mcp copy that differs from the pin and exit non-zero,
without writing a file and without network access, and SHALL treat a digest
record for a different version than the pin as a difference.

#### Scenario: Sync runs with nothing to change
- **WHEN** every dir-mcp copy already matches the pin and the sync runs
- **THEN** no file changes and no network request is made

#### Scenario: Check mode finds a stale compose file
- **WHEN** `DIR_MCP_VERSION` is bumped and the sync is not run, and check
  mode runs
- **THEN** it exits non-zero, names each stale file, tells the reader to run
  `task versions:sync`, and no file changed

### Requirement: The dir-mcp digest comes from ghcr.io only when needed
`scripts/tools/sync_versions.bash` SHALL look up the dir-mcp index digest on
ghcr.io only when `scripts/lib/dir-mcp-image.txt` is missing or names another
version than the pin, and SHALL record it only from a manifest-list or OCI
index response.

#### Scenario: Sync runs after a bump
- **WHEN** `DIR_MCP_VERSION` changes and `task versions:sync` runs with
  network access
- **THEN** it fetches the index digest from ghcr.io once, writes the record,
  and rewrites the Dockerfile and both compose files

#### Scenario: ghcr.io returns a single-platform manifest
- **WHEN** the manifest response for the dir-mcp tag has a single-platform
  content type
- **THEN** the generator exits non-zero and leaves the record, the Dockerfile
  and the compose files unchanged

### Requirement: Renovate leaves the dir-mcp image pins to the generator
When Renovate bumps `DIR_MCP_VERSION`, the same pull request SHALL carry the
refreshed dir-mcp image pins, produced by the `versions:sync` post-upgrade
task, whose file filters SHALL include `scripts/lib/dir-mcp-image.txt` and
both compose files. Renovate's dockerfile and docker-compose managers SHALL
stay disabled for the dir-mcp image, so that they never open a bump for a
generated copy.

#### Scenario: Renovate bumps dir-mcp
- **WHEN** Renovate opens a pull request changing `DIR_MCP_VERSION`
- **THEN** that pull request also updates the dir-mcp checksums, the
  Dockerfile `ARG` default and digest, both compose `image:` lines and the
  digest record, and `task versions:check` passes on its branch

#### Scenario: Renovate sees a generated dir-mcp copy
- **WHEN** Renovate scans the Dockerfile `FROM` line or a compose `image:`
  line for dir-mcp
- **THEN** it opens no pull request for the dir-mcp image, because the
  dockerfile and docker-compose managers are disabled for it
