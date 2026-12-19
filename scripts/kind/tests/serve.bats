#!/usr/bin/env bats
# Tests of scripts/kind/serve.bash against stubs of kubectl, docker and uv.

setup() {
    FIXTURE_REPO="$BATS_TEST_TMPDIR/repo"
    mkdir -p "$FIXTURE_REPO/scripts/kind" "$FIXTURE_REPO/scripts/lib" "$FIXTURE_REPO/.tools/kind" "$FIXTURE_REPO/.tools/bin" \
        "$FIXTURE_REPO/coffeeAGNTCY/coffee_agents/lungo"
    cp "$BATS_TEST_DIRNAME/../serve.bash" "$BATS_TEST_DIRNAME/../lib.sh" "$BATS_TEST_DIRNAME/../groups.sh" "$FIXTURE_REPO/scripts/kind/"
    cp "$BATS_TEST_DIRNAME/../../lib/clone_namespace.sh" "$FIXTURE_REPO/scripts/lib/"
    cat >"$FIXTURE_REPO/.tools/bin/kubectl" <<'EOS'
#!/usr/bin/env bash
echo "kubectl $*" >>"$STUB_LOG"
echo "$$" >>"$STUB_PIDS"
case "$*" in
    *"svc/agentic-workflows-api"*) echo "Forwarding from 127.0.0.1:41001 -> 9105" ;;
    *) echo "Forwarding from 127.0.0.1:41002 -> 9090" ;;
esac
exec sleep 60
EOS
    cat >"$FIXTURE_REPO/.tools/bin/docker" <<'EOS'
#!/usr/bin/env bash
echo "docker $*" >>"$STUB_LOG"
[[ -e "$STUB_NOPROXY" ]] && exit 1
echo "127.0.0.1:41003"
EOS
    cat >"$FIXTURE_REPO/.tools/bin/uv" <<'EOS'
#!/usr/bin/env bash
echo "uv $* [cwd=$PWD]" >>"$STUB_LOG"
echo "URLS=$UI_CLUSTER_URLS" >>"$STUB_LOG"
echo "REPLAY=${UI_CLUSTER_REPLAY-unset}" >>"$STUB_LOG"
echo "GROUP=$UI_SERVE_GROUP" >>"$STUB_LOG"
[[ -e "$STUB_UVFAIL" ]] && exit 3
exit 0
EOS
    chmod +x "$FIXTURE_REPO/.tools/bin/"*
    export STUB_LOG="$BATS_TEST_TMPDIR/log" STUB_PIDS="$BATS_TEST_TMPDIR/pids" STUB_NOPROXY="$BATS_TEST_TMPDIR/noproxy" STUB_UVFAIL="$BATS_TEST_TMPDIR/uvfail"
    export CLONE_NAMESPACE=t1
    touch "$FIXTURE_REPO/.tools/kind/t1-logistics.kubeconfig"
    SCRIPT="$FIXTURE_REPO/scripts/kind/serve.bash"
}

@test "forwards the supervisor and the workflows API and runs the serve test with their URLs" {
    run "$SCRIPT" --role logistics
    [ "$status" -eq 0 ]
    grep -q "^kubectl --kubeconfig $FIXTURE_REPO/.tools/kind/t1-logistics.kubeconfig port-forward svc/logistics-supervisor :9090" "$STUB_LOG"
    grep -q "^kubectl --kubeconfig $FIXTURE_REPO/.tools/kind/t1-logistics.kubeconfig port-forward svc/agentic-workflows-api :9105" "$STUB_LOG"
    grep -q '^URLS={"agentic_workflows": "http://127.0.0.1:41001", "logistics": "http://127.0.0.1:41002"}$' "$STUB_LOG"
    grep -q "^GROUP=logistics$" "$STUB_LOG"
    grep -q "^uv run pytest tests/integration/ui_serve/test_serve_cluster.py -p no:cacheprovider -s \[cwd=.*/lungo\]" "$STUB_LOG"
}

@test "gives the browser tests the replay proxy of the cluster" {
    run "$SCRIPT" --role logistics
    [ "$status" -eq 0 ]
    grep -q '^REPLAY={"url": "http://127.0.0.1:41003", "key": "kind-test"}$' "$STUB_LOG"
}

@test "without a proxy container the run is for the real model and has no replay control" {
    touch "$STUB_NOPROXY"
    run "$SCRIPT" --role logistics
    [ "$status" -eq 0 ]
    grep -q "^REPLAY=unset$" "$STUB_LOG"
}

@test "the exit code is that of the serve test" {
    touch "$STUB_UVFAIL"
    run "$SCRIPT" --role logistics
    [ "$status" -eq 3 ]
}

@test "the port-forwards are stopped when it ends" {
    run "$SCRIPT" --role logistics
    [ "$status" -eq 0 ]
    while read -r pid; do
        ! kill -0 "$pid" 2>/dev/null
    done <"$STUB_PIDS"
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
