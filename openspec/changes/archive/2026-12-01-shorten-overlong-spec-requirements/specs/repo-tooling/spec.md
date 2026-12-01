# Spec Delta

## MODIFIED Requirements

### Requirement: Every repo operation follows the same five-layer pattern
An operation added to this repo (a check, a validation, a piece of
tooling) SHALL be built as: a script under `scripts/` (or
`scripts/lib/` for a shared helper), a Taskfile task wrapping exactly
that script, a skill under `.agents/skills/` pointing an agent at the
task, CI enforcement running the same task, and a rule under
`.agents/rules/` documenting the convention and cross-linking the other
four layers.

#### Scenario: A new check is added
- **WHEN** a new standing check is added to this repo
- **THEN** it has a script, a Taskfile task wrapping only that script, a
  skill, CI enforcement (via `scripts/checks/check_all.bash`'s parallel list,
  or its own workflow only if its execution model genuinely differs),
  and a rule documenting it - unless it falls under a named exception

### Requirement: Every standing check runs together, in parallel, without failing fast
`task check:all` SHALL run `dashes:check`, `shell:lint`,
`workflows:lint`, `workflows:check-permissions`, `pins:check`, and any
further check added to `scripts/checks/check_all.bash`'s parallel list,
in parallel. It SHALL run every one of them to completion regardless of
any other's outcome, and SHALL end its output with a summary line
reporting pass/fail for each. It SHALL exit non-zero if any of them
failed.

#### Scenario: One check fails, others pass
- **WHEN** `task check:all` is run and exactly one of its checks would
  fail on its own
- **THEN** all of them still run to completion, the summary reports each
  one's own pass/fail, and the overall command exits non-zero

## ADDED Requirements

### Requirement: Pipeline exceptions are named, not silent gaps
A documented exception SHALL apply when an operation is a judgment-call
convention no script can reliably check, is CI-only orchestration with
no meaningful local invocation, is the bootstrap tooling itself, or is
a purely generative one-shot action with nothing standing left to check
once it runs. Each such exception SHALL be named explicitly, and SHALL
NOT be left as a silent gap.

#### Scenario: An operation matches a documented exception kind
- **WHEN** an operation is a judgment-call convention, CI-only
  orchestration, the bootstrap tooling, or a one-shot generator
- **THEN** it omits the layers that exception covers only when the
  exception is named, and it is not left as a silent gap
