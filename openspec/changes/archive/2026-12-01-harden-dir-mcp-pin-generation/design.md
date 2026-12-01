# Design

## Context

PR #889 added the dir-mcp image pins to `sync_versions.bash`. Review reproduced four gaps (see proposal.md). The digest record reader accepts only `<x.y.z> sha256:<64-hex>`, while the writer stores `DIR_MCP_VERSION` as is. In check mode a stale record leaves the digest unknown without network, so the compose files, whose only version signal is the tag next to the digest, are skipped. `check_single_installs` lists tool pins in `literal_re` and in the marker allowance regex, and `DIR_MCP` is in neither. The Renovate regex annotation in `versions.sh` still orders `-mcp.<build>` releases above plain ones.

## Goals / Non-Goals

**Goals:**
- No input leaves the repo in a state its own tools cannot read.
- Check mode names every stale dir-mcp copy, as the spec says.
- A second hand-edited dir-mcp pin is caught like a second uv pin.

**Non-Goals:**
- No widening of the record parser: the project no longer publishes `-mcp.<build>` tags, and plain `x.y.z` stays the supported shape.
- No change to the single-platform manifest rule or the ghcr.io lookup.
- No consolidation of test cases beyond the groups the review named.

## Decisions

1. **Validate the pin before any write, in both modes (the reviewer's alternative was to widen the parser).** A `validate_dir_mcp_version` step runs first in `run_sync` and `run_check`, so a bad pin also stops the Node and uv writes of the same run. Widening the parser would keep a prerelease shape alive that the project dropped, and Renovate would keep proposing it.

2. **Renovate proposes plain releases only.** The `versioning` regex annotation becomes `^(?<major>\d+)\.(?<minor>\d+)\.(?<patch>\d+)$`. A tag that does not match is not a valid version for that regex, so `v1.4.0-mcp.1` is never a candidate. The main spec's requirement and scenarios change with it. Together with decision 1, a build-suffixed pin can neither arrive from Renovate nor be written by a human without a clear error.

3. **Check mode builds the compose files with the recorded digest.** When the fresh digest is unknown, `sync_dir_mcp` still rewrites the compose files, using the record's digest, or a zero-filled placeholder digest when the record is missing. The result differs from the committed file whenever the version in the tag differs, so the file is named. The Dockerfile `FROM` digest stays skipped as before, since its `ARG` default already carries the version.

4. **The literal check lists dir-mcp.** `DIR_MCP` joins `literal_re`, and the marker allowance regex accepts `ARG DIR_MCP_VERSION=<semver>` under the marker, so `docker/Dockerfile.python-agent` stays clean.

5. **A missing Dockerfile ends `check_dir_mcp` early, and that is documented, not changed.** The check already fails with "is missing", and `check_uv` does the same. A comment says so, which answers the review point without a behavior change.

6. **Consolidate with `bats_test_function`.** The pinned bats 1.14 supports registering a test per table row, each with its own description, so failure output stays specific. Only the two groups named in the review are consolidated: the check-mode "differs" cases in `sync_versions.bats` and the Python image Dockerfile cases in `check_versions.bats`. Test names stay the same.

## Risks / Trade-offs

- **A stricter pin format.** A genuine `-mcp.<build>` upstream release would now need a spec decision before it can be adopted. That is intended: it is the explicit choice recorded in decisions 1 and 2.
- **The placeholder digest in check mode.** It exists only inside the temporary tree that check mode builds and compares, so it is never written to the repo.
- **Dynamic tests hide cases from a quick read.** The tables are short, sit next to their helper, and keep the original descriptions, so each case is still searchable by name.

## Open Questions

None that change what gets built.
