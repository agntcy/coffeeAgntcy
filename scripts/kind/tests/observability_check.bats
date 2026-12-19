#!/usr/bin/env bats
# Tests of scripts/kind/observability_check.bash against stubs of kubectl and curl.

setup() {
    FIXTURE_REPO="$BATS_TEST_TMPDIR/repo"
    mkdir -p "$FIXTURE_REPO/scripts/kind" "$FIXTURE_REPO/scripts/lib" "$FIXTURE_REPO/.tools/kind" "$FIXTURE_REPO/.tools/bin"
    cp "$BATS_TEST_DIRNAME/../observability_check.bash" "$BATS_TEST_DIRNAME/../lib.sh" "$BATS_TEST_DIRNAME/../groups.sh" "$FIXTURE_REPO/scripts/kind/"
    cp "$BATS_TEST_DIRNAME/../../lib/clone_namespace.sh" "$FIXTURE_REPO/scripts/lib/"
    cat >"$FIXTURE_REPO/.tools/bin/kubectl" <<'EOS'
#!/usr/bin/env bash
echo "kubectl $*" >>"$STUB_LOG"
case "$*" in
    *"get pods"*) echo "pod/clickhouse-shard0-0" ;;
    *" exec "*) printf '%s\n' "${STUB_ROWS:-42}" ;;
    *port-forward*)
        echo "Forwarding from 127.0.0.1:41234 -> 3000"
        exec sleep 60
        ;;
esac
EOS
    cat >"$FIXTURE_REPO/.tools/bin/curl" <<'EOS'
#!/usr/bin/env bash
echo "curl $*" >>"$STUB_LOG"
out=""
prev=""
for arg in "$@"; do [[ "$prev" == "-o" ]] && out="$arg"; prev="$arg"; done
case "$*" in
    *"/health"*) printf '%s' "${STUB_HEALTH:-{\"status\":\"OK\"}}" ;;
    *"/api/dashboards/uid/"*)
        printf '{}' >"$out"
        printf '%s' "${STUB_DASHBOARD_CODE:-200}"
        ;;
esac
EOS
    chmod +x "$FIXTURE_REPO/.tools/bin/"*
    export STUB_LOG="$BATS_TEST_TMPDIR/log"
    export CLONE_NAMESPACE=t1
    touch "$FIXTURE_REPO/.tools/kind/t1-observability.kubeconfig"
    SCRIPT="$FIXTURE_REPO/scripts/kind/observability_check.bash"
}

@test "passes when there are spans, the datasource is healthy and the dashboard exists" {
    run "$SCRIPT" --role observability --timeout 3
    [ "$status" -eq 0 ]
    [[ "$output" == *"42 spans"* ]]
    grep -q "exec pod/clickhouse-shard0-0 -- clickhouse-client" "$STUB_LOG"
    grep -q "port-forward svc/lungo-local-cluster-grafana :80" "$STUB_LOG"
    grep -q "/api/datasources/uid/clickhouse-ds/health" "$STUB_LOG"
    grep -q "/api/dashboards/uid/lungo-dashboard" "$STUB_LOG"
}

@test "fails when otel_traces has no spans of the services" {
    STUB_ROWS=0 run "$SCRIPT" --role observability --timeout 3
    [ "$status" -eq 1 ]
    [[ "$output" == *"no spans"* ]]
}

@test "fails when the datasource is not healthy" {
    STUB_HEALTH='{"status":"ERROR"}' run "$SCRIPT" --role observability --timeout 3
    [ "$status" -eq 1 ]
    [[ "$output" == *"not healthy"* ]]
}

@test "fails when the dashboard does not exist" {
    STUB_DASHBOARD_CODE=404 run "$SCRIPT" --role observability --timeout 3
    [ "$status" -eq 1 ]
    [[ "$output" == *"dashboard"* ]]
}

@test "a role without ClickHouse and Grafana is a usage error" {
    run "$SCRIPT" --role auction
    [ "$status" -eq 2 ]
}

@test "a missing kubeconfig is an error" {
    rm "$FIXTURE_REPO/.tools/kind/t1-observability.kubeconfig"
    run "$SCRIPT" --role observability
    [ "$status" -eq 1 ]
}

@test "an unknown option is a usage error" {
    run "$SCRIPT" --bogus
    [ "$status" -eq 2 ]
}
