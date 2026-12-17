#!/usr/bin/env bats
# Tests of scripts/kind/smoke.bash against stubs of kubectl and curl.

setup() {
    FIXTURE_REPO="$BATS_TEST_TMPDIR/repo"
    SUP="$FIXTURE_REPO/coffeeAGNTCY/coffee_agents/lungo/agents/supervisors/logistics"
    mkdir -p "$FIXTURE_REPO/scripts/kind" "$FIXTURE_REPO/scripts/lib" "$FIXTURE_REPO/.tools/kind" "$FIXTURE_REPO/.tools/bin" "$SUP"
    echo '{"logistics_prompts": [{"prompt": "order 500 lbs", "description": "d"}]}' >"$SUP/suggested_prompts.json"
    cp "$BATS_TEST_DIRNAME/../smoke.bash" "$BATS_TEST_DIRNAME/../lib.sh" "$BATS_TEST_DIRNAME/../groups.sh" "$FIXTURE_REPO/scripts/kind/"
    cp "$BATS_TEST_DIRNAME/../../lib/clone_namespace.sh" "$FIXTURE_REPO/scripts/lib/"
    cat >"$FIXTURE_REPO/.tools/bin/kubectl" <<'EOS'
#!/usr/bin/env bash
echo "kubectl $*" >>"$STUB_LOG"
if [[ "$*" == *port-forward* ]]; then
    echo $$ >"$STUB_PID"
    # Every forward listens on a port of its own, as kubectl picks a free one.
    echo "Forwarding from 127.0.0.1:$((41233 + $(grep -c port-forward "$STUB_LOG"))) -> 9090"
    # kubectl ends a port-forward when the first connection finds nothing
    # listening in the pod.
    if [[ -e "$STUB_DIE_ONCE" ]]; then
        rm "$STUB_DIE_ONCE"
        echo 'error: lost connection to pod'
        exit 1
    fi
    exec sleep 60
fi
EOS
    cat >"$FIXTURE_REPO/.tools/bin/curl" <<'EOS'
#!/usr/bin/env bash
echo "curl $*" >>"$STUB_LOG"
out=""
prev=""
for arg in "$@"; do [[ "$prev" == "-o" ]] && out="$arg"; prev="$arg"; done
case "$*" in
    *"/health"*) [[ -e "$STUB_NOHEALTH" ]] && exit 7; printf '200' ;;
    *"/agent/prompt"*)
        [[ -e "$STUB_FAIL" ]] && { printf '500'; exit 0; }
        if [[ -e "$STUB_INIT" ]]; then
            n="$(cat "$STUB_INIT")"
            if [[ "$n" -gt 0 ]]; then echo $((n - 1)) >"$STUB_INIT"; printf '503'; exit 0; fi
        fi
        printf '%s' "${STUB_BODY:-{\"response\":\"answered\"}}" >"$out"
        printf '200'
        ;;
esac
EOS
    chmod +x "$FIXTURE_REPO/.tools/bin/"*
    export STUB_LOG="$BATS_TEST_TMPDIR/log" STUB_FAIL="$BATS_TEST_TMPDIR/fail" STUB_NOHEALTH="$BATS_TEST_TMPDIR/nohealth" STUB_PID="$BATS_TEST_TMPDIR/pid" STUB_INIT="$BATS_TEST_TMPDIR/init" STUB_DIE_ONCE="$BATS_TEST_TMPDIR/die-once"
    export CLONE_NAMESPACE=t1
    touch "$FIXTURE_REPO/.tools/kind/t1-logistics.kubeconfig"
    SCRIPT="$FIXTURE_REPO/scripts/kind/smoke.bash"
}

@test "forwards the supervisor service, waits for health and asks the first suggested prompt" {
    run "$SCRIPT" --role logistics --health-timeout 3
    [ "$status" -eq 0 ]
    grep -q "^kubectl --kubeconfig $FIXTURE_REPO/.tools/kind/t1-logistics.kubeconfig port-forward svc/logistics-supervisor :9090" "$STUB_LOG"
    grep "/agent/prompt" "$STUB_LOG" | grep -q '"prompt": "order 500 lbs"'
    [[ "$output" == *"answered"* ]]
}

@test "starts the port-forward again when kubectl ended it before the service listened" {
    touch "$STUB_DIE_ONCE"
    run "$SCRIPT" --role logistics --health-timeout 10
    [ "$status" -eq 0 ]
    [ "$(grep -c 'port-forward svc/logistics-supervisor' "$STUB_LOG")" -eq 2 ]
    [[ "$output" == *"answered"* ]]
}

@test "asks the restarted port-forward, not the one that ended" {
    touch "$STUB_DIE_ONCE"
    run "$SCRIPT" --role logistics --health-timeout 10
    [ "$status" -eq 0 ]
    grep -q "port-forward to logistics-supervisor: http://127.0.0.1:41235" <<<"$output"
    [ "$(grep -c 'curl .*127.0.0.1:41234' "$STUB_LOG")" -le 1 ]
    grep -q 'curl .*127.0.0.1:41235/agent/prompt' "$STUB_LOG"
}

@test "stops the port-forward when it is done" {
    run "$SCRIPT" --role logistics --health-timeout 3
    [ "$status" -eq 0 ]
    pid="$(cat "$STUB_PID")"
    ! kill -0 "$pid" 2>/dev/null
}

@test "a service that never gets healthy is an error" {
    touch "$STUB_NOHEALTH"
    run "$SCRIPT" --role logistics --health-timeout 2
    [ "$status" -eq 1 ]
    [[ "$output" == *"not healthy"* ]]
    # What a failed run on a CI runner needs: what the port-forward said and
    # what one more request to the service returns.
    [[ "$output" == *"port-forward log:"* ]]
    [[ "$output" == *"Forwarding from 127.0.0.1:"* ]]
    [[ "$output" == *"last request:"* ]]
    [[ "$output" == *"last health status:"* ]]
}

@test "a prompt that is not answered with 200 is an error" {
    touch "$STUB_FAIL"
    run "$SCRIPT" --role logistics --health-timeout 3
    [ "$status" -eq 1 ]
    [[ "$output" == *"500"* ]]
}

@test "a supervisor that is still initializing is asked again" {
    echo 2 >"$STUB_INIT"
    run "$SCRIPT" --role logistics --health-timeout 30
    [ "$status" -eq 0 ]
    [ "$(grep -c '/agent/prompt' "$STUB_LOG")" -eq 3 ]
}

@test "a supervisor that never finishes initializing is an error" {
    echo 1000 >"$STUB_INIT"
    run "$SCRIPT" --role logistics --health-timeout 4
    [ "$status" -eq 1 ]
    [[ "$output" == *"503"* ]]
}

@test "an empty response is an error" {
    STUB_BODY='{"response":""}' run "$SCRIPT" --role logistics --health-timeout 3
    [ "$status" -eq 1 ]
    [[ "$output" == *"empty"* ]]
}

@test "a missing kubeconfig is an error that names the cluster" {
    rm "$FIXTURE_REPO/.tools/kind/t1-logistics.kubeconfig"
    run "$SCRIPT" --role logistics
    [ "$status" -eq 1 ]
    [[ "$output" == *"t1-logistics"* ]]
}

@test "an unknown role is a usage error" {
    run "$SCRIPT" --role nonsense
    [ "$status" -eq 2 ]
}
