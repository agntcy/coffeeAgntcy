#!/usr/bin/env bats
# Mocked test for run_ui_tests.bash: the script computes its own REPO_ROOT
# from BASH_SOURCE, so the fixture is a directory holding a copy of the
# script, the two frontend directories and a fake npm (first on PATH) that
# records the directory, the arguments, UI_SERVE_GROUP and LLM_RECORD_ENV_FILE.

FIXTURE_REPO="$BATS_TEST_TMPDIR/repo"

setup() {
    agents="$FIXTURE_REPO/coffeeAGNTCY/coffee_agents"
    mkdir -p "$FIXTURE_REPO/scripts/ui" "$BATS_TEST_TMPDIR/bin"
    mkdir -p "$agents/corto/exchange/frontend" "$agents/lungo/frontend"
    cp "$BATS_TEST_DIRNAME/../run_ui_tests.bash" "$FIXTURE_REPO/scripts/ui/run_ui_tests.bash"
    chmod +x "$FIXTURE_REPO/scripts/ui/run_ui_tests.bash"
    SCRIPT="$FIXTURE_REPO/scripts/ui/run_ui_tests.bash"

    cat >"$BATS_TEST_TMPDIR/bin/npm" <<EOS
#!/usr/bin/env bash
echo "\$PWD|\$*|\${UI_SERVE_GROUP:-unset}|\${LLM_RECORD_ENV_FILE:-unset}|backend=\${LLM_TEST_BACKEND:-unset}|key=\${LITELLM_PROXY_API_KEY:-unset}" >> "$BATS_TEST_TMPDIR/npm.log"
exit "\$(cat "$FIXTURE_REPO/npm_exit" 2>/dev/null || echo 0)"
EOS
    chmod +x "$BATS_TEST_TMPDIR/bin/npm"
    PATH="$BATS_TEST_TMPDIR/bin:$PATH"
}

@test "runs the corto UI tests in the exchange frontend" {
    run "$SCRIPT" corto

    [ "$status" -eq 0 ]
    grep -q "corto/exchange/frontend|run test:ui|unset|unset" "$BATS_TEST_TMPDIR/npm.log"
}

@test "runs the lungo UI tests of the auction group by default" {
    run "$SCRIPT" lungo

    [ "$status" -eq 0 ]
    grep -q "lungo/frontend|run test:ui|auction|unset" "$BATS_TEST_TMPDIR/npm.log"
}

@test "passes the group, the env file and the Playwright arguments through" {
    echo "LITELLM_PROXY_API_KEY=secret-value" >"$BATS_TEST_TMPDIR/real.env"

    run "$SCRIPT" lungo --group logistics --env-file "$BATS_TEST_TMPDIR/real.env" -- --grep smoke

    [ "$status" -eq 0 ]
    grep -q "lungo/frontend|run test:ui -- --grep smoke|logistics|$BATS_TEST_TMPDIR/real.env" "$BATS_TEST_TMPDIR/npm.log"
    [[ "$output" != *secret-value* ]]
}

@test "--backend fake selects the fake proxy and leaves the credentials alone" {
    run env -u LITELLM_PROXY_API_KEY "$SCRIPT" corto --backend fake

    [ "$status" -eq 0 ]
    grep -q "|backend=fake|key=unset" "$BATS_TEST_TMPDIR/npm.log"
}

@test "--backend real reads the model credentials from the env file without printing them" {
    echo "LITELLM_PROXY_API_KEY=secret-value" >"$BATS_TEST_TMPDIR/real.env"

    run env -u LITELLM_PROXY_API_KEY "$SCRIPT" corto --backend real --env-file "$BATS_TEST_TMPDIR/real.env"

    [ "$status" -eq 0 ]
    grep -q "|backend=real|key=secret-value" "$BATS_TEST_TMPDIR/npm.log"
    [[ "$output" != *secret-value* ]]
}

@test "--backend real needs an env file" {
    run "$SCRIPT" corto --backend real

    [ "$status" -eq 2 ]
    [[ "$output" == *"--backend real needs --env-file"* ]]
}

@test "rejects an unknown backend" {
    run "$SCRIPT" corto --backend maybe

    [ "$status" -eq 2 ]
    [[ "$output" == *"unknown backend"* ]]
}

@test "rejects an unknown project" {
    run "$SCRIPT" nope

    [ "$status" -eq 2 ]
    [[ "$output" == *"unknown project"* ]]
}

@test "rejects a group for corto" {
    run "$SCRIPT" corto --group auction

    [ "$status" -eq 2 ]
}

@test "rejects a missing env file" {
    run "$SCRIPT" corto --env-file "$BATS_TEST_TMPDIR/missing.env"

    [ "$status" -eq 2 ]
    [[ "$output" == *"env file not found"* ]]
}

@test "returns the exit code of the Playwright run" {
    echo 1 >"$FIXTURE_REPO/npm_exit"

    run "$SCRIPT" corto

    [ "$status" -eq 1 ]
}
