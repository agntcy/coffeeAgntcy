# Design

## Context

See proposal.md for why. The five long requirement bodies are in `openspec/specs/ci-gate/spec.md` and `openspec/specs/repo-tooling/spec.md`. OpenSpec counts only the text before the first scenario, and warns above 500 characters.

## Goals / Non-Goals

**Goals:**

- Each of those requirements states one behavior and stays at or under 500 characters.
- Behavior that moves out of a requirement remains normative, in a new requirement with its own scenario.
- Existing scenarios stay on the requirement they already test.

**Non-Goals:**

- Changing CI Gate, `task check:all`, or the five-layer pipeline.
- Editing any spec that did not warn.
- Regenerating the OpenSpec skills.

## Decisions

1. Split in the main specs, recorded as a delta. Each shortened requirement is `MODIFIED` with its header and scenarios kept. Each behavior removed from that body is `ADDED` with a new scenario. The `task check:all` requirement only loses a parenthetical example, so it is `MODIFIED` and gains no new requirement.

2. Apply the same wording to the main specs in this change. There is no code to land separately from the spec text.

## Risks / Trade-offs

- [A shortened sentence drops a constraint] The new requirements repeat the removed sentences for the Taskfile entry points, the settle delay and consecutive quiet polls, the summary step running both when the wait settles and when it times out, and the named-exception rule. The named failing conclusions stay in the summary requirement.
- [Readers look up one requirement and miss the split] Each new requirement sits directly after the requirement it was split from.
