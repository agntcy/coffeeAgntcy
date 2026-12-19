#!/usr/bin/env bats
# Tests of scripts/kind/directory.bash against stubs of kubectl, dirctl and jq.

setup() {
    FIXTURE_REPO="$BATS_TEST_TMPDIR/repo"
    LUNGO="$FIXTURE_REPO/coffeeAGNTCY/coffee_agents/lungo"
    mkdir -p "$FIXTURE_REPO/scripts/kind" "$FIXTURE_REPO/scripts/lib" "$FIXTURE_REPO/.tools/kind" "$FIXTURE_REPO/.tools/bin" \
        "$LUNGO/config/docker/dir" "$LUNGO/scripts"
    cp "$BATS_TEST_DIRNAME/../directory.bash" "$BATS_TEST_DIRNAME/../lib.sh" "$FIXTURE_REPO/scripts/kind/"
    cp "$BATS_TEST_DIRNAME/../../lib/clone_namespace.sh" "$FIXTURE_REPO/scripts/lib/"
    cat >"$LUNGO/docker-compose.yaml" <<'EOS'
services:
  dir-api-server:
    image: ghcr.io/agntcy/dir-apiserver:v1.8.0@sha256:aaa
  postgres:
    image: docker.io/library/postgres:16.6-bookworm@sha256:bbb
  zot:
    image: ghcr.io/project-zot/zot:v2.1.15@sha256:ccc
    ports:
      - 5555:5000
EOS
    echo "DIRECTORY_SERVER_LISTEN_ADDRESS=0.0.0.0:8888" >"$LUNGO/config/docker/dir/apiserver.env"
    echo '{"http": {"port": "5000"}}' >"$LUNGO/config/docker/dir/zot-config.json"
    cat >"$LUNGO/scripts/push_oasf_records.sh" <<'EOS'
#!/usr/bin/env bash
echo "push $*" >>"$STUB_LOG"
[[ -e "$STUB_PUSHFAIL" ]] && exit 1
exit 0
EOS
    chmod +x "$LUNGO/scripts/push_oasf_records.sh"
    cat >"$FIXTURE_REPO/.tools/bin/kubectl" <<'EOS'
#!/usr/bin/env bash
echo "kubectl $*" >>"$STUB_LOG"
if [[ "$*" == *port-forward* ]]; then
    echo "Forwarding from 127.0.0.1:41999 -> 8888"
    exec sleep 60
fi
if [[ "$*" == *"apply"* ]]; then cat >>"$STUB_APPLIED"; fi
[[ "$*" == *"create configmap"* ]] && echo "apiVersion: v1"
exit 0
EOS
    chmod +x "$FIXTURE_REPO/.tools/bin/kubectl"
    for tool in dirctl jq; do
        printf '#!/usr/bin/env bash\nexit 0\n' >"$FIXTURE_REPO/.tools/bin/$tool"
        chmod +x "$FIXTURE_REPO/.tools/bin/$tool"
    done
    export STUB_LOG="$BATS_TEST_TMPDIR/log" STUB_APPLIED="$BATS_TEST_TMPDIR/applied" STUB_PUSHFAIL="$BATS_TEST_TMPDIR/pushfail"
    export CLONE_NAMESPACE=t1
    touch "$FIXTURE_REPO/.tools/kind/t1-recruiter.kubeconfig"
    SCRIPT="$FIXTURE_REPO/scripts/kind/directory.bash"
}

@test "applies postgres, zot and the directory API server with the images of the compose file" {
    run "$SCRIPT" --role recruiter
    [ "$status" -eq 0 ]
    for image in "ghcr.io/agntcy/dir-apiserver:v1.8.0@sha256:aaa" "docker.io/library/postgres:16.6-bookworm@sha256:bbb" "ghcr.io/project-zot/zot:v2.1.15@sha256:ccc"; do
        grep -q "image: $image" "$STUB_APPLIED"
    done
    for service in "name: postgres" "name: zot" "name: dir-api-server"; do
        grep -q "$service" "$STUB_APPLIED"
    done
}

@test "builds the config maps from the files of the compose setup" {
    run "$SCRIPT" --role recruiter
    [ "$status" -eq 0 ]
    grep -q "create configmap dir-apiserver-env --from-env-file=$LUNGO/config/docker/dir/apiserver.env" "$STUB_LOG"
    grep -q "create configmap zot-config --from-file=config.json=$LUNGO/config/docker/dir/zot-config.json" "$STUB_LOG"
}

@test "waits for the three deployments and pushes the records through a port-forward" {
    run "$SCRIPT" --role recruiter
    [ "$status" -eq 0 ]
    for d in postgres zot dir-api-server; do
        grep -q "rollout status deployment/$d" "$STUB_LOG"
    done
    grep -q "^push --server-addr 127.0.0.1:41999" "$STUB_LOG"
}

@test "a failing push is an error" {
    touch "$STUB_PUSHFAIL"
    run "$SCRIPT" --role recruiter
    [ "$status" -eq 1 ]
    [[ "$output" == *"push"* ]]
}

@test "a missing kubeconfig is an error that names the cluster" {
    rm "$FIXTURE_REPO/.tools/kind/t1-recruiter.kubeconfig"
    run "$SCRIPT" --role recruiter
    [ "$status" -eq 1 ]
    [[ "$output" == *"t1-recruiter"* ]]
}

@test "an unknown role is a usage error" {
    run "$SCRIPT" --role nonsense
    [ "$status" -eq 2 ]
}
