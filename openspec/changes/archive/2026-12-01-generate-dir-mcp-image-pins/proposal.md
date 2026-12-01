# Proposal

## Why

`DIR_MCP_VERSION` in `scripts/lib/versions.sh` pins the dir-mcp binary, but the dir-mcp container image is pinned by hand in four more places: the `FROM` line of `docker/Dockerfile.python-agent`, the lungo and recruiter compose files, and the docs that quote the tag. Renovate's dockerfile and compose managers bump those separately from `versions.sh`, so the binary and the image can drift apart. Node and uv already solved this with a generated copy, so dir-mcp should work the same way. See issue #888.

## What Changes

- `task versions:sync` (`scripts/tools/sync_versions.bash`) also rewrites every dir-mcp image pin from `DIR_MCP_VERSION`: the `ARG DIR_MCP_VERSION` default and the `@sha256:` of the dir-mcp `FROM` line in `docker/Dockerfile.python-agent`, the literal `image:` line in the lungo and recruiter compose files, and a new digest record `scripts/lib/dir-mcp-image.txt`.
- The digest lookup learns ghcr.io, next to Docker Hub, with the same refusal of single-platform manifests.
- The docs that quote the dir-mcp image tag stop naming a version, so no doc copy can go stale.
- `task versions:check` gains a dir-mcp check: the Dockerfile `FROM` must use `${DIR_MCP_VERSION}`, and the sync check mode reports any stale copy offline.
- Renovate stops proposing its own dir-mcp image bumps in the Dockerfile and compose files. A `DIR_MCP_VERSION` bump already runs `sync_versions.bash`, and the compose files join that task's `fileFilters`.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `repo-tooling`: adds requirements for the generated dir-mcp image pins, the generator and check coverage of them, and Renovate leaving those pins to the generator. Existing requirements are untouched.

## Impact

- Code: `scripts/tools/sync_versions.bash`, `scripts/checks/check_versions.bash`, `scripts/tools/tests/sync_versions.bats`, `scripts/checks/tests/check_versions.bats`.
- Config and data: `renovate.json`, `scripts/lib/dir-mcp-image.txt` (new), `docker/Dockerfile.python-agent`, `coffeeAGNTCY/coffee_agents/lungo/docker-compose.yaml`, `coffeeAGNTCY/coffee_agents/recruiter/docker/docker-compose.yaml`.
- Docs: `docs/tool-versions.md`, the `version-sync` rule, the `manage-repo-tooling` skill, the `Taskfile.yaml` description of `versions:sync`, the recruiter README and `agent_directory_integration.md`.
- Stacked on #887 (the 1.3.9 upgrade). No change to the installed binary or to runtime behavior.
