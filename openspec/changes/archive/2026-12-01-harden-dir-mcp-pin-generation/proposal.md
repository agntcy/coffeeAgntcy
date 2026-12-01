# Proposal

## Why

Review of PR #889 (the generated dir-mcp image pins) found four gaps, all reproduced: a `DIR_MCP_VERSION` with an `-mcp.<build>` suffix makes the sync write a digest record that its own reader rejects, leaving every later sync and check failing until a hand edit; check mode does not name the stale compose files after a bump, although the spec says it names each stale file; the version check does not catch a literal `DIR_MCP_VERSION` in another Dockerfile, although it does for `UV_VERSION`; and two comments still describe the generator before dir-mcp joined it. See issue #888.

## What Changes

- `sync_versions.bash` refuses a `DIR_MCP_VERSION` that is not a plain `<major>.<minor>.<patch>` version, in write and check mode, before it writes any file, with an error that names the pin.
- Renovate stops proposing `-mcp.<build>` releases: the versioning regex annotation for `DIR_MCP_VERSION` in `scripts/lib/versions.sh` accepts plain versions only. The main spec's ordering requirement and its two `-mcp` scenarios are replaced to match.
- Check mode builds the compose files with the new version and the recorded digest when the fresh digest is unknown offline, so it names both stale compose files.
- `check_versions.bash` treats a literal `DIR_MCP_VERSION` assignment like a literal `UV_VERSION`, and still allows the generated `ARG` default under its marker.
- The stale sync header and the `check_build_args` comment are updated. A comment in `check_dir_mcp` records why a missing Dockerfile ends that function early.
- The near-duplicate bats cases named in the review are consolidated into case tables.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `repo-tooling`: the Renovate requirement now proposes only plain dir-mcp releases, and two requirements are added: the generator refuses a pin it cannot read back, and a literal dir-mcp pin outside `versions.sh` fails the check.

## Impact

- Code: `scripts/tools/sync_versions.bash`, `scripts/checks/check_versions.bash`, `scripts/lib/versions.sh` (annotation only), and the two bats files `scripts/tools/tests/sync_versions.bats` and `scripts/checks/tests/check_versions.bats`.
- Docs: one sentence each in `docs/tool-versions.md` and the version-sync rule about the plain pin format and the literal check.
- Stacked on #887 and #881 through PR #889. No change to the installed binary or to any runtime behavior.
