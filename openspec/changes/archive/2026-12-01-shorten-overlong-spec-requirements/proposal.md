# Proposal

## Why

OpenSpec 1.17 warns when a requirement body is longer than 500 characters, and `openspec validate --strict` fails on that warning. Five requirements in the main specs already exceed the limit. Their behavior is unchanged; each one states more than one behavior, or includes an example, in the requirement body.

## What Changes

- Split three `ci-gate` requirements so each states one behavior. The summary requirement keeps the failing-outcome list. The Taskfile entry points, the settle delay and consecutive quiet polls, and the rule that the summary step runs both when the wait settles and when it times out each become their own requirement.
- Split the five-layer `repo-tooling` requirement so the exception rule is its own requirement.
- Drop the parenthetical example from the `task check:all` requirement. The parallel list in `scripts/checks/check_all.bash` stays the source of which checks run.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `ci-gate`: The toolchain-independence, sibling-wait, and summary requirements are split so each requirement states one behavior.
- `repo-tooling`: The five-layer requirement is split from its exception rule, and the `task check:all` requirement drops an example that pushed it over 500 characters.

## Impact

Main specs only: `openspec/specs/ci-gate/spec.md` and `openspec/specs/repo-tooling/spec.md`. No scripts, workflows, or task behavior change.
