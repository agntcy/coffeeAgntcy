# Spec Delta

## MODIFIED Requirements

### Requirement: CI Gate has no toolchain dependency of its own
`ci-gate.yaml` SHALL invoke `scripts/ci-gate/wait-for-sibling-runs.sh`
and `scripts/ci-gate/summarize-ci-gate.sh` directly (not via `task`, and
without bootstrapping this repo's pinned toolchain first). These scripts
need only `bash`, `jq`, and an authenticated `gh`, all already present
on a GitHub-hosted runner.

#### Scenario: CI Gate runs
- **WHEN** `ci-gate.yaml` runs
- **THEN** it does not run `./scripts/setup.sh` or install any pinned
  tool - only checkout, then the two scripts directly

### Requirement: CI Gate waits for every sibling run on the same commit to finish
CI Gate SHALL poll for every other workflow run triggered on the same
commit SHA (the pull request's head SHA for a `pull_request` event, or
the pushed SHA otherwise) until each has reached a terminal (`completed`)
status, or until an overall timeout elapses.

#### Scenario: A sibling run is still in progress
- **WHEN** another workflow run on the same commit is not yet
  `completed`
- **THEN** CI Gate keeps polling rather than reporting settled

#### Scenario: The overall timeout is reached
- **WHEN** the overall timeout elapses before every sibling run reaches a
  terminal status
- **THEN** CI Gate treats the run as not settled, and every
  still-pending sibling counts as a failure in the summary

### Requirement: The summary reports every sibling run and the overall decision
Once the wait step has finished (settled or timed out), CI Gate SHALL
write a table listing every sibling run's name, status, conclusion, and
link, then decide overall pass/fail. A sibling run counts as passing
only if it is `completed` with conclusion `success` or `skipped`. Any
other outcome, including `failure`, `startup_failure`, `cancelled`,
`timed_out`, `neutral`, or still pending when the timeout was reached,
counts as failing.

#### Scenario: Every sibling run succeeded
- **WHEN** every sibling run (including `checks.yaml`) completed with
  `success` or `skipped`
- **THEN** the summary reports every check as passing and CI Gate exits
  zero

#### Scenario: A sibling run failed
- **WHEN** any sibling run completed with a conclusion other than
  `success` or `skipped`, or never reached `completed` before the
  timeout
- **THEN** the summary marks that run as failing and CI Gate exits
  non-zero, even if every other sibling passed

## ADDED Requirements

### Requirement: CI Gate's scripts stay reachable through the Taskfile
`task ci-gate:wait` and `task ci-gate:summarize` SHALL remain the
Taskfile entry points for `scripts/ci-gate/wait-for-sibling-runs.sh` and
`scripts/ci-gate/summarize-ci-gate.sh`, for local and agent use, as
`.agents/rules/meta/repo-operation-pipeline.md` requires. CI Gate itself
SHALL NOT go through `task` to reach those scripts.

#### Scenario: A local run uses the Taskfile entry points
- **WHEN** `task ci-gate:wait` or `task ci-gate:summarize` is run
- **THEN** it invokes the same script `ci-gate.yaml` invokes directly

### Requirement: CI Gate settles only after a delay and consecutive quiet polls
CI Gate SHALL wait an initial settle delay before the first poll, so
runs that have not been scheduled yet are still counted. It SHALL
require a configured number of consecutive polls with nothing pending
before considering the set settled, and one quiet poll SHALL NOT be
enough.

#### Scenario: Sibling runs are not scheduled yet
- **WHEN** CI Gate begins waiting and a sibling run for the same commit
  has not been scheduled
- **THEN** the initial settle delay elapses before the first poll, and
  one quiet poll is not enough to treat the set as settled

### Requirement: The summary step always runs
The summary step SHALL run both when the wait step settles and when it
times out.

#### Scenario: The wait step timed out
- **WHEN** the wait step reaches the overall timeout instead of settling
- **THEN** the summary step still runs
