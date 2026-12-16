#!/usr/bin/env bats
# Tests of scripts/kind/wait_ready.bash against a stub of kubectl.

setup() {
    FIXTURE_REPO="$BATS_TEST_TMPDIR/repo"
    mkdir -p "$FIXTURE_REPO/scripts/kind" "$FIXTURE_REPO/scripts/lib" "$FIXTURE_REPO/.tools/kind" "$FIXTURE_REPO/.tools/bin"
    cp "$BATS_TEST_DIRNAME/../wait_ready.bash" "$BATS_TEST_DIRNAME/../lib.sh" "$FIXTURE_REPO/scripts/kind/"
    cp "$BATS_TEST_DIRNAME/../../lib/clone_namespace.sh" "$FIXTURE_REPO/scripts/lib/"
    cat >"$FIXTURE_REPO/.tools/bin/kubectl" <<'EOS'
#!/usr/bin/env bash
echo "kubectl $*" >>"$STUB_LOG"
case "$*" in
    *"get deployments,statefulsets"*) printf 'deployment.apps/slim\ndeployment.apps/brazil-farm\nstatefulset.apps/nats\n' ;;
    *"rollout status"*)
        [[ -e "$STUB_FAIL" && "$*" == *"$(cat "$STUB_FAIL")"* ]] && { echo "error: timed out waiting"; exit 1; }
        echo "successfully rolled out"
        ;;
    *"get pods"*) echo "brazil-farm-abc 0/1 CrashLoopBackOff" ;;
    *"describe"*) echo "described" ;;
    *) exit 0 ;;
esac
EOS
    chmod +x "$FIXTURE_REPO/.tools/bin/kubectl"
    export STUB_LOG="$BATS_TEST_TMPDIR/log" STUB_FAIL="$BATS_TEST_TMPDIR/fail"
    export CLONE_NAMESPACE=t1
    touch "$FIXTURE_REPO/.tools/kind/t1-auction.kubeconfig"
    SCRIPT="$FIXTURE_REPO/scripts/kind/wait_ready.bash"
}

@test "waits for the rollout of every deployment and statefulset with the kubeconfig of the cluster" {
    run "$SCRIPT" --role auction --timeout 30
    [ "$status" -eq 0 ]
    for w in deployment.apps/slim deployment.apps/brazil-farm statefulset.apps/nats; do
        grep -q "^kubectl --kubeconfig $FIXTURE_REPO/.tools/kind/t1-auction.kubeconfig rollout status $w --timeout=30s" "$STUB_LOG"
    done
}

@test "names the workloads that did not become ready and shows their pods" {
    echo "deployment.apps/brazil-farm" >"$STUB_FAIL"
    run "$SCRIPT" --role auction --timeout 5
    [ "$status" -eq 1 ]
    [[ "$output" == *"not ready: deployment.apps/brazil-farm"* ]]
    [[ "$output" != *"not ready: deployment.apps/slim"* ]]
    [[ "$output" == *"CrashLoopBackOff"* ]]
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
