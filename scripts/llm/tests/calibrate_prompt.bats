#!/usr/bin/env bats
# Mocked end-to-end test for calibrate_prompt.bash, with a fake uv that
# records the directory, the PYTHONPATH and the arguments it was given.

FIXTURE_REPO="$BATS_TEST_TMPDIR/repo"

setup() {
    mkdir -p "$FIXTURE_REPO/scripts/llm" "$FIXTURE_REPO/.tools/bin"
    project="$FIXTURE_REPO/coffeeAGNTCY/coffee_agents/corto"
    mkdir -p "$project/tests/recordings" "$project/tests/prompt_cases" "$FIXTURE_REPO/coffeeAGNTCY/coffee_agents/lungo"
    echo '{}' >"$project/tests/recordings/corto-exchange-0-abc12345.json"
    echo '{}' >"$project/tests/prompt_cases/corto-exchange-0-abc12345.json"
    cp "$BATS_TEST_DIRNAME/../calibrate_prompt.bash" "$FIXTURE_REPO/scripts/llm/calibrate_prompt.bash"
    chmod +x "$FIXTURE_REPO/scripts/llm/calibrate_prompt.bash"
    SCRIPT="$FIXTURE_REPO/scripts/llm/calibrate_prompt.bash"

    cat >"$FIXTURE_REPO/.tools/bin/uv" <<EOS
#!/usr/bin/env bash
echo "\$PWD|\$PYTHONPATH|\$*" >> "$BATS_TEST_TMPDIR/uv.log"
exit "\$(cat "$FIXTURE_REPO/uv_exit" 2>/dev/null || echo 0)"
EOS
    chmod +x "$FIXTURE_REPO/.tools/bin/uv"
}

@test "calibrates the prompt from its recording and expectations" {
    run "$SCRIPT" corto corto-exchange-0-abc12345

    [ "$status" -eq 0 ]
    grep -q "coffee_agents/corto|../llm_testkit/src|run python -m llm_testkit.calibrate_cli --recording tests/recordings/corto-exchange-0-abc12345.json --expectations tests/prompt_cases/corto-exchange-0-abc12345.json" "$BATS_TEST_TMPDIR/uv.log"
}

@test "passes extra options to the calibration command" {
    run "$SCRIPT" corto corto-exchange-0-abc12345 --min-pass-rate 0.9

    [ "$status" -eq 0 ]
    grep -q -- "--min-pass-rate 0.9" "$BATS_TEST_TMPDIR/uv.log"
}

@test "returns the verdict of the command: flaky is exit 1" {
    echo 1 >"$FIXTURE_REPO/uv_exit"

    run "$SCRIPT" corto corto-exchange-0-abc12345

    [ "$status" -eq 1 ]
}

@test "names a missing recording and runs nothing" {
    rm "$project/tests/recordings/corto-exchange-0-abc12345.json"

    run "$SCRIPT" corto corto-exchange-0-abc12345

    [ "$status" -eq 2 ]
    [[ "$output" == *"recordings/corto-exchange-0-abc12345.json not found"* ]]
    [ ! -f "$BATS_TEST_TMPDIR/uv.log" ]
}

@test "names a missing expectations file" {
    rm "$project/tests/prompt_cases/corto-exchange-0-abc12345.json"

    run "$SCRIPT" corto corto-exchange-0-abc12345

    [ "$status" -eq 2 ]
    [[ "$output" == *"prompt_cases/corto-exchange-0-abc12345.json not found"* ]]
}

@test "rejects a prompt id that could leave the recordings directory" {
    run "$SCRIPT" corto "../../etc/passwd"

    [ "$status" -eq 2 ]
    [[ "$output" == *"characters outside"* ]]
    [ ! -f "$BATS_TEST_TMPDIR/uv.log" ]
}

@test "rejects an unknown project" {
    run "$SCRIPT" recruiter corto-exchange-0-abc12345

    [ "$status" -eq 2 ]
    [[ "$output" == *"unknown project"* ]]
}

@test "rejects a missing prompt id" {
    run "$SCRIPT" corto

    [ "$status" -eq 2 ]
    [[ "$output" == *usage* ]]
}
