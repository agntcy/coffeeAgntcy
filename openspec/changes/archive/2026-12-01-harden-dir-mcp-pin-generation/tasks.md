# Tasks

## 1. Tests first (red)

- [x] 1.1 In `scripts/tools/tests/sync_versions.bats`, add tests that a `DIR_MCP_VERSION` of `1.4.0-mcp.1` makes sync and check mode exit non-zero, name `DIR_MCP_VERSION`, and change no file (including the Node and uv copies)
- [x] 1.2 Add a check-mode test that, after a plain version bump with no sync, the output names both compose files, and one where the record is missing and both compose files are still named
- [x] 1.3 In `scripts/checks/tests/check_versions.bats`, add tests that an extra Dockerfile with `ARG DIR_MCP_VERSION=1.3.9` fails and names the file, and that the generated default under its marker still passes
- [x] 1.4 Run both bats files and confirm the new tests fail for the right reason

## 2. Fixes

- [x] 2.1 Add `validate_dir_mcp_version` to `sync_versions.bash`, run first in write and check mode, with an error that names the pin and the unsupported suffix
- [x] 2.2 In `sync_dir_mcp`, when the digest is unknown, still build the compose files with the recorded digest or a placeholder, so check mode names them
- [x] 2.3 Add `DIR_MCP` to `literal_re` and to the marker allowance regex in `check_versions.bash`
- [x] 2.4 Narrow the Renovate `versioning` regex annotation for `DIR_MCP_VERSION` in `scripts/lib/versions.sh` to plain `x.y.z`
- [x] 2.5 Fix the `sync_versions.bash` header (digest sources) and the `check_build_args` comment, and comment why `check_dir_mcp` returns early for a missing Dockerfile
- [x] 2.6 Run both bats files until they pass

## 3. Consolidate the duplicated cases

- [x] 3.1 Turn the check-mode "differs" cases in `sync_versions.bats` into one helper and a case table registered with `bats_test_function`, keeping each description
- [x] 3.2 Turn the Python image Dockerfile cases in `check_versions.bats` into one helper and a case table, keeping each description
- [x] 3.3 Confirm the test count and every description are unchanged, and both files pass

## 4. Verify and finish

- [x] 4.1 Validate the Renovate config and re-run the Renovate dry run for dir-mcp (no `-mcp.N` candidate, plain release still proposed)
- [x] 4.2 Run `task check:all` and fix what it reports
- [x] 4.3 Review the full diff as a reviewer would, and fix what it finds
- [x] 4.4 Archive this change with `openspec archive harden-dir-mcp-pin-generation --yes` once every task is done and verified
