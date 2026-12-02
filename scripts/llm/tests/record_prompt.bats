#!/usr/bin/env bats
# Mocked end-to-end test for record_prompt.bash: the script computes its own
# REPO_ROOT from BASH_SOURCE and prefers $REPO_ROOT/.tools/bin/uv, so the
# fixture is a directory holding a copy of the script, the two project
# directories and a fake uv that records the directory, the arguments and
# the LLM_RECORD_ENV_FILE it was started with.

FIXTURE_REPO="$BATS_TEST_TMPDIR/repo"

setup() {
    mkdir -p "$FIXTURE_REPO/scripts/llm" "$FIXTURE_REPO/.tools/bin"
    mkdir -p "$FIXTURE_REPO/coffeeAGNTCY/coffee_agents/corto" "$FIXTURE_REPO/coffeeAGNTCY/coffee_agents/lungo"
    cp "$BATS_TEST_DIRNAME/../record_prompt.bash" "$FIXTURE_REPO/scripts/llm/record_prompt.bash"
    chmod +x "$FIXTURE_REPO/scripts/llm/record_prompt.bash"
    SCRIPT="$FIXTURE_REPO/scripts/llm/record_prompt.bash"

    cat >"$FIXTURE_REPO/.tools/bin/uv" <<EOS
#!/usr/bin/env bash
echo "\$PWD|\$*|\${LLM_RECORD_ENV_FILE:-unset}" >> "$BATS_TEST_TMPDIR/uv.log"
exit "\$(cat "$FIXTURE_REPO/uv_exit" 2>/dev/null || echo 0)"
EOS
    chmod +x "$FIXTURE_REPO/.tools/bin/uv"
}

@test "records 100 samples by default in the project directory" {
    run "$SCRIPT" corto brazil

    [ "$status" -eq 0 ]
    grep -q "coffee_agents/corto|run pytest tests/integration/llm -k brazil --llm-record 100 -p no:cacheprovider|unset" "$BATS_TEST_TMPDIR/uv.log"
}

@test "passes the sample count and the env file through" {
    echo "LITELLM_PROXY_API_KEY=secret-value" >"$BATS_TEST_TMPDIR/real.env"

    run "$SCRIPT" lungo auction --samples 7 --env-file "$BATS_TEST_TMPDIR/real.env"

    [ "$status" -eq 0 ]
    grep -q "coffee_agents/lungo|.*-k auction --llm-record 7 .*|$BATS_TEST_TMPDIR/real.env" "$BATS_TEST_TMPDIR/uv.log"
}

@test "never prints the contents of the env file" {
    echo "LITELLM_PROXY_API_KEY=secret-value" >"$BATS_TEST_TMPDIR/real.env"

    run "$SCRIPT" corto brazil --env-file "$BATS_TEST_TMPDIR/real.env"

    [[ "$output" != *secret-value* ]]
}

@test "fails with the exit code of the test run" {
    echo 3 >"$FIXTURE_REPO/uv_exit"

    run "$SCRIPT" corto brazil

    [ "$status" -eq 3 ]
}

@test "rejects an unknown project without running anything" {
    run "$SCRIPT" recruiter brazil

    [ "$status" -eq 2 ]
    [[ "$output" == *"unknown project"* ]]
    [ ! -f "$BATS_TEST_TMPDIR/uv.log" ]
}

@test "rejects a missing selector" {
    run "$SCRIPT" corto

    [ "$status" -eq 2 ]
    [[ "$output" == *usage* ]]
}

@test "rejects a sample count that is not a positive integer" {
    for bad in 0 -1 abc 1.5 ""; do
        run "$SCRIPT" corto brazil --samples "$bad"
        [ "$status" -eq 2 ]
    done
    [ ! -f "$BATS_TEST_TMPDIR/uv.log" ]
}

@test "rejects an env file that does not exist" {
    run "$SCRIPT" corto brazil --env-file "$BATS_TEST_TMPDIR/missing.env"

    [ "$status" -eq 2 ]
    [[ "$output" == *"env file not found"* ]]
}

@test "rejects an unknown argument" {
    run "$SCRIPT" corto brazil --verbose

    [ "$status" -eq 2 ]
    [[ "$output" == *"unknown argument"* ]]
}

@test "says so when uv is missing" {
    rm "$FIXTURE_REPO/.tools/bin/uv"
    PATH="/usr/bin:/bin" run "$SCRIPT" corto brazil

    [ "$status" -eq 2 ]
    [[ "$output" == *"uv not found"* ]]
}
