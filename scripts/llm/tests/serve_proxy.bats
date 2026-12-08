#!/usr/bin/env bats
# Mocked end-to-end test for serve_proxy.bash, with a fake uv that records the
# directory, the PYTHONPATH and the arguments it was given.

FIXTURE_REPO="$BATS_TEST_TMPDIR/repo"

setup() {
    mkdir -p "$FIXTURE_REPO/scripts/llm" "$FIXTURE_REPO/.tools/bin"
    mkdir -p "$FIXTURE_REPO/coffeeAGNTCY/coffee_agents/corto" "$FIXTURE_REPO/coffeeAGNTCY/coffee_agents/lungo"
    cp "$BATS_TEST_DIRNAME/../serve_proxy.bash" "$FIXTURE_REPO/scripts/llm/serve_proxy.bash"
    chmod +x "$FIXTURE_REPO/scripts/llm/serve_proxy.bash"
    SCRIPT="$FIXTURE_REPO/scripts/llm/serve_proxy.bash"

    cat >"$FIXTURE_REPO/.tools/bin/uv" <<EOS
#!/usr/bin/env bash
echo "\$PWD|\$PYTHONPATH|\$*" >> "$BATS_TEST_TMPDIR/uv.log"
exit "\$(cat "$FIXTURE_REPO/uv_exit" 2>/dev/null || echo 0)"
EOS
    chmod +x "$FIXTURE_REPO/.tools/bin/uv"
}

@test "serves the recordings of the project from its directory" {
    run "$SCRIPT" corto

    [ "$status" -eq 0 ]
    grep -q "coffee_agents/corto|../llm_testkit/src|run python -m llm_testkit.proxy_cli tests/recordings" "$BATS_TEST_TMPDIR/uv.log"
}

@test "passes the options through" {
    run "$SCRIPT" lungo --port 8123 --mode sample --seed 4

    [ "$status" -eq 0 ]
    grep -q "coffee_agents/lungo|.*tests/recordings --port 8123 --mode sample --seed 4" "$BATS_TEST_TMPDIR/uv.log"
}

@test "rejects an unknown project" {
    run "$SCRIPT" nope

    [ "$status" -eq 2 ]
    [[ "$output" == *"unknown project"* ]]
}

@test "needs a project" {
    run "$SCRIPT"

    [ "$status" -eq 2 ]
}

@test "returns the exit code of the proxy" {
    echo 2 >"$FIXTURE_REPO/uv_exit"

    run "$SCRIPT" corto

    [ "$status" -eq 2 ]
}
