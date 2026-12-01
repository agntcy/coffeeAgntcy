---
name: bash-script-testing
description: >-
  Every bash script anywhere in this repository needs tests, no
  exceptions: a shared helper under a lib/*.sh-style directory gets unit
  tests for its functions (loaded via source), and an executable script
  gets a mocked end-to-end test that runs it as a subprocess with any
  external command it depends on stubbed. Checked by `task
  tests:coverage` (scripts/checks/check_bash_test_coverage.bash), which
  also runs as part of `task check:all` in .github/workflows/checks.yaml.
---

# Bash script testing

## Rule

Every bash script anywhere in this repository needs tests, using `bats`
(`bats-core`, the same framework already pinned in
`scripts/lib/versions.sh` and bootstrapped by `task setup`):

- A shared helper under `scripts/lib/*.sh` - always `source`d by another
  script, never executed directly - gets **unit tests**: a `.bats` file
  sources it and calls its functions directly, mocking any external
  command those functions call (`uname`, etc.) via
  `scripts/lib/testing.sh`'s `mock_command`.
- An executable script anywhere else in the repository gets a **mocked
  end-to-end test**: a `.bats` file runs it as a real subprocess (`run
  path/to/script.bash ...`), with every external command it shells out
  to (`gh`, `docker`, `git`, ...) mocked the same way, and fixture input
  in place of real repo or API state.

A script's test lives at `<its-own-directory>/tests/<name>.bats` -
`scripts/checks/check_dashes.bash`'s test is
`scripts/checks/tests/check_dashes.bats`, `scripts/lib/platform.sh`'s is
`scripts/lib/tests/platform.bats`.

There is no exceptions list: `scripts/checks/check_bash_test_coverage.bash`
fails on *any* script with no test, full stop. Every script that existed
when this rule was introduced was backfilled with a real test in the same
effort, including `coffeeAGNTCY/coffee_agents/lungo/scripts/push_oasf_records.sh`
(tested for its current shape even though it's also the subject of its
own separate, already-planned refactor) - a temporary, hardcoded
allow-list existed during that backfill (the same shape as
`repo-operation-pipeline.md`'s own "Known exceptions" list) and was
removed once it emptied out.

## Why

None of this repo's scripts had a single automated test before this rule:
a regression only surfaced when the script ran for real, by which point
it was already blocking someone - CI gating, a toolchain install, a
dashes/lint/pin/permission check. Two kinds of script need two different
test shapes because retrofitting either one is unnecessary: a
`scripts/lib/*.sh` file is already safely `source`-able (it's never
executed directly), so unit-testing its functions needs no code change;
an executable script is already a self-contained subprocess a Taskfile
task or CI job invokes as-is, so a mocked end-to-end test needs no code
change either. Neither requires a `main()`-guard refactor or any other
restructuring - which is exactly why this rule could be introduced
without opening a project to retrofit tests onto every pre-existing
script first.

## How to apply

- Writing a new `scripts/lib/*.sh` helper: write
  `scripts/lib/tests/<name>.bats` alongside it, sourcing it directly and
  testing each function's real behavior, including its error paths - not
  just its happy path.
- Writing a new executable script anywhere in the repository: write
  `<its-directory>/tests/<name>.bats`, running it with `run` and mocking
  every external command it depends on - a passing test that secretly
  hit a real network call or a real installed tool isn't a mocked
  end-to-end test, it's an accidental integration test that only works
  on some machines.
- `load '../../lib/testing.sh'` (adjust the `../` count to the test
  file's own depth) for `mock_setup`/`mock_command`/`mock_teardown` - see
  [`scripts/lib/testing.sh`](../../../scripts/lib/testing.sh)'s own
  header comment for the exact usage shape, and
  [`scripts/ci-gate/tests/wait-for-sibling-runs.bats`](../../../scripts/ci-gate/tests/wait-for-sibling-runs.bats)
  for a worked example mocking a real external command (`gh`).
- A test that creates or commits in a throwaway git repository calls
  `isolate_git_env` (also in `scripts/lib/testing.sh`) from `setup()`, so
  the developer's global git hooks, signing and templates cannot change the
  result.
- To run the whole suite: `task tests:bash` (wraps
  [scripts/checks/check_bash_tests.bash](../../../scripts/checks/check_bash_tests.bash),
  see [Taskfile.yaml](../../../Taskfile.yaml)). To audit that every
  script has one: `task tests:coverage` (wraps
  [scripts/checks/check_bash_test_coverage.bash](../../../scripts/checks/check_bash_test_coverage.bash)).
  Both run as part of `task check:all` and the `Checks` workflow.
- `task tests:bash` runs the `.bats` files concurrently (one bats process
  per file, `BATS_JOBS` at once, default the CPU count capped at 8), so a
  test never relies on state outside `BATS_TEST_TMPDIR`/`BATS_FILE_TMPDIR`
  and never on the order of files. A test that fetches many real-looking
  URLs through a mocked `curl` should limit the work to the tool it is
  about (see `CHECKSUM_TOOLS` in
  [scripts/tools/update_checksums.bash](../../../scripts/tools/update_checksums.bash)),
  because a mocked `curl` call with a real-host URL can cost over a second
  on a machine with endpoint security.
- This rule doesn't require "thorough" by automation - a test file
  existing is checkable, whether it actually exercises every meaningful
  branch isn't. Judge that the same way any other review judgment call
  gets made - see `self-review-after-change`/`pre-finalize-checks`.
- See the `testing-bash-scripts` skill for the full workflow.
