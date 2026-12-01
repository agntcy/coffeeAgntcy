# Tasks

## 1. Tests first (red)

- [x] 1.1 In `scripts/tools/tests/sync_versions.bats`, extend the fixture (`build_fixture`) with a `DIR_MCP_VERSION` line in `versions.sh`, `scripts/lib/dir-mcp-image.txt`, an `ARG DIR_MCP_VERSION` plus dir-mcp `FROM` in `docker/Dockerfile.python-agent`, and a `dir-mcp-server` service in both compose files; supply `DIR_MCP_IMAGE_DIGEST` so curl stays mocked
- [x] 1.2 Add sync tests: a bump rewrites the `ARG` default, the Dockerfile digest, both compose `image:` lines and the record; a run with nothing to change changes no file and makes no network call; a compose file with no dir-mcp `image:` line fails and leaves files unchanged
- [x] 1.3 Add check-mode tests: a stale compose line, a stale Dockerfile default and a record for another version each exit non-zero and name the file, with no file written and no network
- [x] 1.4 Add a digest-lookup test with a mocked ghcr.io response: an OCI index response is recorded, a single-platform response fails without writing
- [x] 1.5 In `scripts/checks/tests/check_versions.bats`, add `check_dir_mcp` cases: a Dockerfile `FROM` with a numeric tag fails, a `FROM` without `${DIR_MCP_VERSION}` fails, a compose build block passing `DIR_MCP_VERSION` fails, a doc naming `ghcr.io/agntcy/dir-mcp:<version>` fails, and a clean fixture passes
- [x] 1.6 Run both bats files and confirm the new tests fail for the right reason

## 2. Generator

- [x] 2.1 Give `fetch_manifest_list_digest` a registry parameter (Docker Hub or ghcr.io) with the token URL and host per registry, keeping the shared single-platform refusal
- [x] 2.2 Add `sync_dir_mcp`: resolve the digest (override `DIR_MCP_IMAGE_DIGEST`, record, or ghcr.io fetch), write `scripts/lib/dir-mcp-image.txt`, rewrite the Dockerfile `ARG` default and `FROM` digest
- [x] 2.3 Add `rewrite_compose_image` and call it for the lungo and recruiter compose files, with the `# managed by task versions:sync` comment above the line
- [x] 2.4 Add the new files to `ALL_RELS`, call `sync_dir_mcp` from `run_sync` and `run_check`, and update the script header and the status messages to name dir-mcp
- [x] 2.5 Run the sync and check-mode tests until they pass

## 3. Standing check

- [x] 3.1 Add `check_dir_mcp` to `scripts/checks/check_versions.bash` and call it with the other checks; update its header and final summary line
- [x] 3.2 Run the `check_versions.bats` tests until they pass

## 4. Generated files and consumers

- [x] 4.1 Add `ARG DIR_MCP_VERSION` with its marker before the first `FROM` in `docker/Dockerfile.python-agent` and switch the dir-mcp `FROM` to `${DIR_MCP_VERSION}`
- [x] 4.2 Add the marker comment above the `dir-mcp-server` `image:` line in both compose files
- [x] 4.3 Reword the three doc lines (recruiter README twice, `agent_directory_integration.md`) so they name the dir-mcp image without a version
- [x] 4.4 Run `task versions:sync` for real against ghcr.io and confirm it writes `scripts/lib/dir-mcp-image.txt` and changes no other file; run it again and confirm it changes nothing and makes no request

## 5. Renovate

- [x] 5.1 Add the dockerfile-manager and docker-compose-manager disable rules for the `ghcr.io/agntcy/dir-mcp` package, with descriptions like the uv rule
- [x] 5.2 Add `scripts/lib/dir-mcp-image.txt` and both compose files to the Toolchain rule's `fileFilters`
- [x] 5.3 Run Renovate's config validation and a dry run of the dockerfile and compose managers against the real files, and confirm no dir-mcp bump is proposed

## 6. Docs and rules

- [x] 6.1 Update `docs/tool-versions.md`, the `Taskfile.yaml` description and summary of `versions:sync`, `.agents/rules/quality/version-sync.md` and the `manage-repo-tooling` skill (step 2 and the `versions:sync` list) to cover dir-mcp
- [x] 6.2 Check that no document still says Renovate manages the dir-mcp `FROM` and compose lines by itself

## 7. Verify and finish

- [x] 7.1 Run `task check:all` and fix what it reports
- [x] 7.2 Review the full diff as a reviewer would, and fix what it finds
- [x] 7.3 Archive this change with `openspec archive generate-dir-mcp-image-pins --yes` once every task is done and verified
