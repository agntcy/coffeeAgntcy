#!/usr/bin/env bats
# Tests of scripts/kind/proxy.bash against stubs of docker and kind.

load 'stubs.bash'

setup() {
    stubs_install
    FIXTURE_REPO="$BATS_TEST_TMPDIR/repo"
    mkdir -p "$FIXTURE_REPO/scripts/kind" "$FIXTURE_REPO/scripts/lib" "$FIXTURE_REPO/scripts/lib" \
        "$FIXTURE_REPO/coffeeAGNTCY/coffee_agents/lungo/tests/recordings" \
        "$FIXTURE_REPO/coffeeAGNTCY/coffee_agents/llm_testkit/src"
    echo '{"model": "azure/gpt-4o"}' >"$FIXTURE_REPO/coffeeAGNTCY/coffee_agents/lungo/tests/recordings/a.json"
    cp "$BATS_TEST_DIRNAME/../proxy.bash" "$BATS_TEST_DIRNAME/../lib.sh" "$FIXTURE_REPO/scripts/kind/"
    cp "$BATS_TEST_DIRNAME/../../lib/clone_namespace.sh" "$BATS_TEST_DIRNAME/../../lib/uv-image.txt" "$FIXTURE_REPO/scripts/lib/"
    SCRIPT="$FIXTURE_REPO/scripts/kind/proxy.bash"
    export CLONE_NAMESPACE=t1
    echo "network=t1-auction" >"$STUB_STATE/clusters/t1-auction"
    echo "t1" >"$STUB_STATE/networks/t1-auction"
}

@test "starts a labelled container named after the cluster on the network of the cluster" {
    run "$SCRIPT" --role auction
    [ "$status" -eq 0 ]
    [ "$(cat "$STUB_STATE/containers/t1-auction-proxy")" = "t1" ]
    grep -q "^docker run -d --name t1-auction-proxy --network t1-auction --label=io.agntcy.coffeeagntcy.clone=t1 " "$STUB_STATE/calls.log"
}

@test "serves the lungo recordings and the testkit read-only, with the pinned image and the token" {
    run "$SCRIPT" --role auction --token abc
    [ "$status" -eq 0 ]
    line="$(grep '^docker run -d' "$STUB_STATE/calls.log")"
    [[ "$line" == *"$FIXTURE_REPO/coffeeAGNTCY/coffee_agents/lungo/tests/recordings:/recordings:ro"* ]]
    [[ "$line" == *"$FIXTURE_REPO/coffeeAGNTCY/coffee_agents/llm_testkit/src:/testkit:ro"* ]]
    read -r uv_version uv_digest < <(grep -v '^#' "$FIXTURE_REPO/scripts/lib/uv-image.txt" | tail -n1)
    [[ "$line" == *"astral/uv:${uv_version}-python3.13-trixie-slim@${uv_digest}"* ]]
    [[ "$line" == *"--host 0.0.0.0 --port 4000 --token abc --log-requests"* ]]
}

@test "prints the settings the services need" {
    run "$SCRIPT" --role auction
    [[ "$output" == *"LITELLM_PROXY_BASE_URL=http://t1-auction-proxy:4000"* ]]
    [[ "$output" == *"LITELLM_PROXY_API_KEY=kind-test"* ]]
    [[ "$output" == *"LLM_MODEL=azure/gpt-4o"* ]]
}

@test "refuses to adopt a container of that name" {
    echo "other" >"$STUB_STATE/containers/t1-auction-proxy"
    run "$SCRIPT" --role auction
    [ "$status" -eq 1 ]
    [ "$(cat "$STUB_STATE/containers/t1-auction-proxy")" = "other" ]
}

@test "a proxy that does not start is removed and reported with its log" {
    touch "$STUB_STATE/fail-proxy"
    run "$SCRIPT" --role auction
    [ "$status" -eq 1 ]
    [[ "$output" == *"stub proxy crashed"* ]]
    [ ! -e "$STUB_STATE/containers/t1-auction-proxy" ]
}

@test "an unknown role is a usage error" {
    run "$SCRIPT" --role nonsense
    [ "$status" -eq 2 ]
}

@test "publishes the port on the loopback only and prints the address for the host" {
    run "$SCRIPT" --role auction
    [ "$status" -eq 0 ]
    grep '^docker run -d' "$STUB_STATE/calls.log" | grep -q -- " -p 127.0.0.1::4000 "
    [[ "$output" == *"export LITELLM_PROXY_HOST_URL=http://127.0.0.1:5999"* ]]
}
