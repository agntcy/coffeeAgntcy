#!/usr/bin/env bats
# Tests of scripts/kind/install_group.bash against a stub of helmfile.

setup() {
    FIXTURE_REPO="$BATS_TEST_TMPDIR/repo"
    CHART="$FIXTURE_REPO/coffeeAGNTCY/coffee_agents/lungo/deployment/helm/local-cluster"
    mkdir -p "$FIXTURE_REPO/scripts/kind" "$FIXTURE_REPO/scripts/lib" "$CHART" "$FIXTURE_REPO/.tools/kind" "$FIXTURE_REPO/.tools/bin"
    cp "$BATS_TEST_DIRNAME/../install_group.bash" "$BATS_TEST_DIRNAME/../lib.sh" "$BATS_TEST_DIRNAME/../groups.sh" "$FIXTURE_REPO/scripts/kind/"
    cp "$BATS_TEST_DIRNAME/../../lib/clone_namespace.sh" "$FIXTURE_REPO/scripts/lib/"
    # The real chart and helmfile, so a change to their shape is noticed.
    REAL="$BATS_TEST_DIRNAME/../../../coffeeAGNTCY/coffee_agents/lungo/deployment/helm/local-cluster"
    cp "$REAL/Chart.yaml" "$REAL/helmfile.yaml" "$CHART/"
    cat >"$FIXTURE_REPO/.tools/bin/helmfile" <<'EOS'
#!/usr/bin/env bash
echo "helmfile $*" >>"$STUB_LOG"
echo "KUBECONFIG=$KUBECONFIG LITELLM_PROXY_BASE_URL=$LITELLM_PROXY_BASE_URL LITELLM_PROXY_API_KEY=$LITELLM_PROXY_API_KEY LLM_MODEL=$LLM_MODEL AZURE_API_KEY=${AZURE_API_KEY-unset}" >>"$STUB_LOG"
[[ -e "$STUB_FAIL" ]] && exit 1
exit 0
EOS
    chmod +x "$FIXTURE_REPO/.tools/bin/helmfile"
    export STUB_LOG="$BATS_TEST_TMPDIR/log" STUB_FAIL="$BATS_TEST_TMPDIR/fail"
    export CLONE_NAMESPACE=t1
    touch "$FIXTURE_REPO/.tools/kind/t1-auction.kubeconfig"
    SCRIPT="$FIXTURE_REPO/scripts/kind/install_group.bash"
    VALUES="$FIXTURE_REPO/.tools/kind/t1-auction.values.yaml"
}

@test "disables every dependency that is not part of the role" {
    run "$SCRIPT" --role auction
    [ "$status" -eq 0 ]
    grep -q -x "logistics-farm:" "$VALUES"
    grep -A1 -x "grafana:" "$VALUES" | grep -q "enabled: false"
    grep -A1 -x "supply-chain-supplier-b:" "$VALUES" | grep -q "enabled: false"
    ! grep -A1 -x "slim:" "$VALUES" | grep -q "enabled: false"
    ! grep -A1 -x "brazil-farm:" "$VALUES" | grep -q "enabled: false"
}

@test "without ClickHouse the collector discards what it receives" {
    run "$SCRIPT" --role auction
    [ "$status" -eq 0 ]
    grep -q "^opentelemetry-collector:" "$VALUES"
    [ "$(grep -c "exporters: \[nop\]" "$VALUES")" -eq 3 ]
    ! grep -A1 -x "opentelemetry-collector:" "$VALUES" | grep -q "enabled: false"
}

@test "with ClickHouse the collector keeps its exporter" {
    touch "$FIXTURE_REPO/.tools/kind/t1-observability.kubeconfig"
    run "$SCRIPT" --role observability
    [ "$status" -eq 0 ]
    ! grep -q "nop" "$FIXTURE_REPO/.tools/kind/t1-observability.values.yaml"
}

@test "pins the images of the role to the loaded tag" {
    run "$SCRIPT" --role auction
    [ "$status" -eq 0 ]
    grep -A4 -x "brazil-farm:" "$VALUES" | grep -q "repository: ghcr.io/agntcy/coffee-agntcy/brazil-farm$"
    grep -A4 -x "brazil-farm:" "$VALUES" | grep -q "tag: kind-t1$"
    grep -A4 -x "brazil-farm:" "$VALUES" | grep -q "pullPolicy: IfNotPresent"
}

@test "runs helmfile with the generated helmfile, the cluster and the proxy settings" {
    run "$SCRIPT" --role auction --model m1
    [ "$status" -eq 0 ]
    grep -q "^helmfile --file $FIXTURE_REPO/.tools/kind/t1-auction.helmfile.yaml --kube-context kind-t1-auction sync" "$STUB_LOG"
    grep -q "KUBECONFIG=$FIXTURE_REPO/.tools/kind/t1-auction.kubeconfig LITELLM_PROXY_BASE_URL=http://t1-auction-proxy:4000 LITELLM_PROXY_API_KEY=kind-test LLM_MODEL=m1 AZURE_API_KEY=unset" "$STUB_LOG"
}

@test "the generated helmfile uses absolute paths and lists the values file last" {
    run "$SCRIPT" --role auction
    [ "$status" -eq 0 ]
    f="$FIXTURE_REPO/.tools/kind/t1-auction.helmfile.yaml"
    grep -q "chart: $CHART\$" "$f"
    grep -q -- "- $CHART/values.yaml" "$f"
    [ "$(tail -n1 "$f")" = "      - $VALUES" ]
}

@test "Azure settings of the caller never reach the services" {
    AZURE_API_KEY=secret run "$SCRIPT" --role auction
    [ "$status" -eq 0 ]
    grep -q "AZURE_API_KEY=unset" "$STUB_LOG"
}

@test "a failing helmfile is exit 1" {
    touch "$STUB_FAIL"
    run "$SCRIPT" --role auction
    [ "$status" -eq 1 ]
}

@test "a missing kubeconfig is an error that names the cluster" {
    rm "$FIXTURE_REPO/.tools/kind/t1-auction.kubeconfig"
    run "$SCRIPT" --role auction
    [ "$status" -eq 1 ]
    [[ "$output" == *"t1-auction"* ]]
}

@test "an unknown role is a usage error" {
    run "$SCRIPT" --role nonsense
    [ "$status" -eq 2 ]
}

@test "the recruiter role points the recruiter at the directory in the block of its image" {
    touch "$FIXTURE_REPO/.tools/kind/t1-recruiter.kubeconfig"
    run "$SCRIPT" --role recruiter
    [ "$status" -eq 0 ]
    f="$FIXTURE_REPO/.tools/kind/t1-recruiter.values.yaml"
    [ "$(grep -c -x "recruiter:" "$f")" -eq 1 ]
    grep -A12 -x "recruiter:" "$f" | grep -q "directoryClientServerAddress: dir-api-server:8888"
    grep -A12 -x "recruiter:" "$f" | grep -q 'CACHE_ENABLED: "false"'
}

@test "the Vietnam farm gets one model session per request" {
    run "$SCRIPT" --role auction
    [ "$status" -eq 0 ]
    f="$FIXTURE_REPO/.tools/kind/t1-auction.values.yaml"
    grep -A12 -x "vietnam-farm:" "$f" | grep -q 'VIETNAM_FARM_SESSION_PER_REQUEST: "true"'
}

@test "the recruiter supervisor gives each prompt without a session its own" {
    touch "$FIXTURE_REPO/.tools/kind/t1-recruiter.kubeconfig"
    run "$SCRIPT" --role recruiter
    [ "$status" -eq 0 ]
    f="$FIXTURE_REPO/.tools/kind/t1-recruiter.values.yaml"
    grep -A12 -x "recruiter-supervisor:" "$f" | grep -q 'RECRUITER_SESSION_WHEN_MISSING: "new"'
}

@test "other roles leave the directory settings alone" {
    run "$SCRIPT" --role auction
    ! grep -q "directoryClientServerAddress" "$VALUES"
}

@test "the weather service is pointed at the stub of the cluster" {
    run "$SCRIPT" --role auction
    [ "$status" -eq 0 ]
    grep -A8 -x "weather-mcp-server:" "$VALUES" | grep -q "openMeteoBase: http://t1-auction-weather:8080/v1/forecast"
    [ "$(grep -c -x "weather-mcp-server:" "$VALUES")" -eq 1 ]
}

@test "roles without the weather service render no stub address" {
    touch "$FIXTURE_REPO/.tools/kind/t1-logistics.kubeconfig"
    run "$SCRIPT" --role logistics
    ! grep -q "openMeteoBase" "$FIXTURE_REPO/.tools/kind/t1-logistics.values.yaml"
}
