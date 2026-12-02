#!/usr/bin/env bats
# Mocked end-to-end test for check_bash_tests.bash: mocks `bats` itself
# to confirm the wrapper discovers every tests/ directory repo-wide, runs
# every .bats file in its own bats invocation (concurrently up to
# BATS_JOBS), and propagates a failing file's exit code - without
# actually running the real suite (which would be circular). Uses the
# fixture-copy trick (the script computes REPO_ROOT from its own real
# location) so the discovered tests/ directories are deterministic
# fixture ones, not this repo's own ever-growing set.

load '../../lib/testing.sh'

REAL_SCRIPT="$BATS_TEST_DIRNAME/../check_bash_tests.bash"

setup() {
    mock_setup
    FIXTURE_ROOT="$BATS_TEST_TMPDIR/repo"
    mkdir -p "$FIXTURE_ROOT/scripts/checks"
    cp "$REAL_SCRIPT" "$FIXTURE_ROOT/scripts/checks/check_bash_tests.bash"
    chmod +x "$FIXTURE_ROOT/scripts/checks/check_bash_tests.bash"
    SCRIPT="$FIXTURE_ROOT/scripts/checks/check_bash_tests.bash"
}

teardown() {
    mock_teardown
}

@test "discovers every tests/ directory repo-wide and runs every .bats file in it" {
    mkdir -p "$FIXTURE_ROOT/scripts/lib/tests" "$FIXTURE_ROOT/scripts/lib/tests/nested" "$FIXTURE_ROOT/other-project/scripts/tests"
    touch "$FIXTURE_ROOT/scripts/lib/tests/a.bats" "$FIXTURE_ROOT/scripts/lib/tests/nested/b.bats" "$FIXTURE_ROOT/other-project/scripts/tests/c.bats"
    touch "$FIXTURE_ROOT/scripts/lib/tests/helper.sh"
    mock_command bats 'echo "called with: $*"; exit 0'

    TOOLS_BIN_DIR="$BATS_TEST_TMPDIR/no-such-dir" run "$SCRIPT"
    [ "$status" -eq 0 ]
    [[ "$output" == *"called with: ./scripts/lib/tests/a.bats"* ]]
    [[ "$output" == *"called with: ./scripts/lib/tests/nested/b.bats"* ]]
    [[ "$output" == *"called with: ./other-project/scripts/tests/c.bats"* ]]
    [[ "$output" != *"helper.sh"* ]]
    [[ "$output" != *"--recursive"* ]]
}

@test "excludes tests/ directories under vendored/tooling directories" {
    mkdir -p "$FIXTURE_ROOT/scripts/lib/tests" \
        "$FIXTURE_ROOT/node_modules/some-pkg/tests" \
        "$FIXTURE_ROOT/.tools/lib/node_modules/bats/tests" \
        "$FIXTURE_ROOT/.venv/lib/tests"
    touch "$FIXTURE_ROOT/scripts/lib/tests/a.bats" \
        "$FIXTURE_ROOT/node_modules/some-pkg/tests/x.bats" \
        "$FIXTURE_ROOT/.tools/lib/node_modules/bats/tests/y.bats" \
        "$FIXTURE_ROOT/.venv/lib/tests/z.bats"
    mock_command bats 'echo "called with: $*"; exit 0'

    TOOLS_BIN_DIR="$BATS_TEST_TMPDIR/no-such-dir" run "$SCRIPT"
    [ "$status" -eq 0 ]
    [[ "$output" == *"./scripts/lib/tests/a.bats"* ]]
    [[ "$output" != *"node_modules"* ]]
    [[ "$output" != *".venv"* ]]
}

@test "reports no tests/ directories found and exits 0 when none exist" {
    mock_command bats 'echo "should not be called"; exit 1'

    TOOLS_BIN_DIR="$BATS_TEST_TMPDIR/no-such-dir" run "$SCRIPT"
    [ "$status" -eq 0 ]
    [[ "$output" == *"no tests/ directories found"* ]]
}

@test "propagates a failing file's exit code, shows its output and still runs the other files" {
    mkdir -p "$FIXTURE_ROOT/scripts/lib/tests"
    touch "$FIXTURE_ROOT/scripts/lib/tests/a.bats" "$FIXTURE_ROOT/scripts/lib/tests/b.bats"
    mock_command bats 'case "$*" in *a.bats) echo "not ok 1 something failed"; exit 1 ;; *) echo "ok 1 fine"; exit 0 ;; esac'

    TOOLS_BIN_DIR="$BATS_TEST_TMPDIR/no-such-dir" run "$SCRIPT"
    [ "$status" -eq 1 ]
    [[ "$output" == *"not ok 1 something failed"* ]]
    [[ "$output" == *"ok 1 fine"* ]]
    [[ "$output" == *"1 of 2 bats files failed"* ]]
}

@test "runs files concurrently up to BATS_JOBS" {
    mkdir -p "$FIXTURE_ROOT/scripts/lib/tests"
    touch "$FIXTURE_ROOT/scripts/lib/tests/a.bats" "$FIXTURE_ROOT/scripts/lib/tests/b.bats" "$FIXTURE_ROOT/scripts/lib/tests/c.bats"
    export RDV="$BATS_TEST_TMPDIR/rendezvous"
    mkdir -p "$RDV"
    # Each mock run waits until all three runs have started: it can only
    # finish when they overlap, so a serial runner times out and fails.
    mock_command bats 'touch "$RDV/$$"
for _ in $(seq 100); do
    [ "$(ls "$RDV" | wc -l)" -ge 3 ] && exit 0
    sleep 0.1
done
echo "never overlapped"; exit 1'

    BATS_JOBS=3 TOOLS_BIN_DIR="$BATS_TEST_TMPDIR/no-such-dir" run "$SCRIPT"
    [ "$status" -eq 0 ]
}

@test "BATS_JOBS=1 runs the files one after another" {
    mkdir -p "$FIXTURE_ROOT/scripts/lib/tests"
    touch "$FIXTURE_ROOT/scripts/lib/tests/a.bats" "$FIXTURE_ROOT/scripts/lib/tests/b.bats" "$FIXTURE_ROOT/scripts/lib/tests/c.bats"
    export LOCK="$BATS_TEST_TMPDIR/lock"
    mock_command bats 'if ! mkdir "$LOCK"; then echo "overlapped"; exit 1; fi
sleep 0.2
rmdir "$LOCK"'

    BATS_JOBS=1 TOOLS_BIN_DIR="$BATS_TEST_TMPDIR/no-such-dir" run "$SCRIPT"
    [ "$status" -eq 0 ]
}

@test "rejects a BATS_JOBS that is not a positive integer" {
    mkdir -p "$FIXTURE_ROOT/scripts/lib/tests"
    touch "$FIXTURE_ROOT/scripts/lib/tests/a.bats"
    mock_command bats 'echo "should not be called"; exit 1'

    BATS_JOBS=zero TOOLS_BIN_DIR="$BATS_TEST_TMPDIR/no-such-dir" run "$SCRIPT"
    [ "$status" -eq 2 ]
    [[ "$output" == *"BATS_JOBS"* ]]
}
