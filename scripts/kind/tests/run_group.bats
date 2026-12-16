#!/usr/bin/env bats
# Tests of scripts/kind/run_group.bash with stubs for the scripts it runs.

setup() {
    FIXTURE="$BATS_TEST_TMPDIR/kind"
    mkdir -p "$FIXTURE"
    cp "$BATS_TEST_DIRNAME/../run_group.bash" "$BATS_TEST_DIRNAME/../groups.sh" "$FIXTURE/"
    for name in cluster weather_stub directory build_images load_images proxy install_group wait_ready smoke observability_check; do
        cat >"$FIXTURE/$name.bash" <<'EOS'
#!/usr/bin/env bash
name="$(basename "$0" .bash)"
echo "$name $*" >>"$STUB_LOG"
[[ "$name $*" == "$STUB_FAIL"* ]] && exit 1
exit 0
EOS
        chmod +x "$FIXTURE/$name.bash"
    done
    export STUB_LOG="$BATS_TEST_TMPDIR/log" STUB_FAIL="none"
    SCRIPT="$FIXTURE/run_group.bash"
}

@test "runs the steps in order for the role and removes the cluster at the end" {
    run "$SCRIPT" --role auction
    [ "$status" -eq 0 ]
    [ "$(cut -d' ' -f1-3 "$STUB_LOG" | paste -sd'|' -)" = "cluster up --role|build_images --role auction|load_images --role auction|proxy --role auction|weather_stub --role auction|install_group --role auction|wait_ready --role auction|smoke --role auction|cluster down --role" ]
}

@test "a role with ClickHouse and Grafana checks the observability stack after the smoke test" {
    run "$SCRIPT" --role observability
    [ "$status" -eq 0 ]
    [ "$(cut -d' ' -f1-2 "$STUB_LOG" | tail -3 | paste -sd'|' -)" = "smoke --role|observability_check --role|cluster down" ]
}

@test "a role without them does not" {
    run "$SCRIPT" --role auction
    ! grep -q "^observability_check" "$STUB_LOG"
}

@test "--keep leaves the cluster up" {
    run "$SCRIPT" --role auction --keep
    [ "$status" -eq 0 ]
    ! grep -q "^cluster down" "$STUB_LOG"
}

@test "a failing step stops the run, removes the cluster and is the exit code" {
    STUB_FAIL="install_group" run "$SCRIPT" --role auction
    [ "$status" -eq 1 ]
    ! grep -q "^wait_ready" "$STUB_LOG"
    grep -q "^cluster down --role auction" "$STUB_LOG"
}

@test "--keep also leaves the cluster after a failure" {
    STUB_FAIL="smoke" run "$SCRIPT" --role auction --keep
    [ "$status" -eq 1 ]
    ! grep -q "^cluster down" "$STUB_LOG"
}

@test "--skip-build reuses the images that exist" {
    run "$SCRIPT" --role auction --skip-build
    [ "$status" -eq 0 ]
    ! grep -q "^build_images" "$STUB_LOG"
    grep -q "^load_images" "$STUB_LOG"
}

@test "--remove-images is passed on to the load" {
    run "$SCRIPT" --role auction --remove-images
    [ "$status" -eq 0 ]
    grep -q "^load_images.*--remove-images" "$STUB_LOG"
}

@test "an unknown option is a usage error before anything runs" {
    run "$SCRIPT" --bogus
    [ "$status" -eq 2 ]
    [ ! -e "$STUB_LOG" ]
}

@test "the recruiter role installs the directory before the services" {
    run "$SCRIPT" --role recruiter
    [ "$status" -eq 0 ]
    [ "$(cut -d' ' -f1 "$STUB_LOG" | paste -sd'|' -)" = "cluster|build_images|load_images|proxy|weather_stub|directory|install_group|wait_ready|smoke|cluster" ]
}

@test "no other role installs the directory" {
    run "$SCRIPT" --role auction
    ! grep -q "^directory" "$STUB_LOG"
}

@test "the roles with the weather service start the weather stub, the others do not" {
    run "$SCRIPT" --role auction
    grep -q "^weather_stub --role auction" "$STUB_LOG"
    : >"$STUB_LOG"
    run "$SCRIPT" --role logistics
    ! grep -q "^weather_stub" "$STUB_LOG"
}
