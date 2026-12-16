#!/usr/bin/env bats
# Tests of scripts/kind/cluster.bash against stubs of docker and kind: which
# resources it creates, how it names and labels them, that it never adopts or
# removes what it did not create, and that it rolls back a failed start.

load 'stubs.bash'

setup() {
    stubs_install
    FIXTURE_REPO="$BATS_TEST_TMPDIR/repo"
    mkdir -p "$FIXTURE_REPO/scripts/kind" "$FIXTURE_REPO/scripts/lib"
    cp "$BATS_TEST_DIRNAME/../cluster.bash" "$BATS_TEST_DIRNAME/../lib.sh" "$FIXTURE_REPO/scripts/kind/"
    cp "$BATS_TEST_DIRNAME/../../lib/clone_namespace.sh" "$FIXTURE_REPO/scripts/lib/"
    chmod +x "$FIXTURE_REPO/scripts/kind/cluster.bash"
    SCRIPT="$FIXTURE_REPO/scripts/kind/cluster.bash"
    export CLONE_NAMESPACE=t1
    LABEL="io.agntcy.coffeeagntcy.clone=t1"
}

@test "up creates a labelled network, then the cluster on that network" {
    run "$SCRIPT" up --role auction
    [ "$status" -eq 0 ]

    grep -q "docker network create --label=$LABEL t1-auction" "$STUB_STATE/calls.log"
    [[ "$(cat "$STUB_STATE/clusters/t1-auction")" == "network=t1-auction" ]]
    [ -s "$FIXTURE_REPO/.tools/kind/t1-auction.kubeconfig" ]
}

@test "up keeps the kubeconfig inside the clone" {
    run "$SCRIPT" up --role auction
    [ "$status" -eq 0 ]
    grep -q -- "--kubeconfig $FIXTURE_REPO/.tools/kind/t1-auction.kubeconfig" "$STUB_STATE/calls.log"
}

@test "up refuses a name that already exists and leaves it alone" {
    mkdir -p "$STUB_STATE/networks"
    echo "other" >"$STUB_STATE/networks/t1-auction"

    run "$SCRIPT" up --role auction
    [ "$status" -eq 1 ]
    [[ "$output" == *"already exists"* ]]
    [ -e "$STUB_STATE/networks/t1-auction" ]
    ! grep -q "docker network rm" "$STUB_STATE/calls.log"
    ! grep -q "kind create" "$STUB_STATE/calls.log"
}

@test "a failed cluster creation rolls back the network" {
    touch "$STUB_STATE/fail-create"

    run "$SCRIPT" up --role auction
    [ "$status" -eq 1 ]
    [ ! -e "$STUB_STATE/networks/t1-auction" ]
    [ ! -e "$FIXTURE_REPO/.tools/kind/t1-auction.kubeconfig" ]
}

@test "down removes the cluster, its labelled containers, the network and the kubeconfig" {
    "$SCRIPT" up --role auction
    echo "t1" >"$STUB_STATE/containers/t1-auction-proxy"

    run "$SCRIPT" down --role auction
    [ "$status" -eq 0 ]
    [ ! -e "$STUB_STATE/clusters/t1-auction" ]
    [ ! -e "$STUB_STATE/containers/t1-auction-proxy" ]
    [ ! -e "$STUB_STATE/networks/t1-auction" ]
    [ ! -e "$FIXTURE_REPO/.tools/kind/t1-auction.kubeconfig" ]
}

@test "down with nothing to remove succeeds" {
    run "$SCRIPT" down --role auction
    [ "$status" -eq 0 ]
}

@test "down leaves a container of the cluster name that carries another label" {
    "$SCRIPT" up --role auction
    echo "someone-else" >"$STUB_STATE/containers/t1-auction-proxy"

    run "$SCRIPT" down --role auction
    [ -e "$STUB_STATE/containers/t1-auction-proxy" ]
}

@test "down leaves a network of that name that carries another label" {
    echo "io.agntcy.coffeeagntcy.clone=someone-else" >"$STUB_STATE/networks/t1-auction"

    run "$SCRIPT" down --role auction
    [ "$status" -eq 1 ]
    [ -e "$STUB_STATE/networks/t1-auction" ]
    [[ "$output" == *"not created by this clone"* ]]
}

@test "list shows the resources of this namespace and not those of another" {
    "$SCRIPT" up --role auction
    echo "t1" >"$STUB_STATE/containers/t1-auction-proxy"
    echo "io.agntcy.coffeeagntcy.clone=t1-b" >"$STUB_STATE/networks/t1-b-auction"
    echo "t1-b" >"$STUB_STATE/containers/t1-b-auction-proxy"
    echo "network=t1-b-auction" >"$STUB_STATE/clusters/t1-b-auction"

    run "$SCRIPT" list
    [ "$status" -eq 0 ]
    [[ "$output" == *"cluster t1-auction"* ]]
    [[ "$output" == *"container t1-auction-proxy"* ]]
    [[ "$output" == *"network t1-auction"* ]]
    [[ "$output" != *"t1-b-auction"* ]]
}

@test "env prints the kubeconfig and the names" {
    "$SCRIPT" up --role auction

    run "$SCRIPT" env --role auction
    [ "$status" -eq 0 ]
    [[ "$output" == *"KUBECONFIG=$FIXTURE_REPO/.tools/kind/t1-auction.kubeconfig"* ]]
    [[ "$output" == *"KIND_CLUSTER_NAME=t1-auction"* ]]
    [[ "$output" == *"KIND_NETWORK=t1-auction"* ]]
}

@test "env fails when the cluster does not exist" {
    run "$SCRIPT" env --role auction
    [ "$status" -eq 1 ]
}

@test "clean without a terminal and without --yes is a usage error" {
    "$SCRIPT" up --role auction

    run "$SCRIPT" clean </dev/null
    [ "$status" -eq 2 ]
    [ -e "$STUB_STATE/clusters/t1-auction" ]
}

@test "clean --yes removes everything list shows and nothing else" {
    "$SCRIPT" up --role auction
    "$SCRIPT" up --role recruiter
    echo "network=other" >"$STUB_STATE/clusters/unrelated"

    run "$SCRIPT" clean --yes
    [ "$status" -eq 0 ]
    [ ! -e "$STUB_STATE/clusters/t1-auction" ]
    [ ! -e "$STUB_STATE/clusters/t1-recruiter" ]
    [ -e "$STUB_STATE/clusters/unrelated" ]
}

@test "clean --namespace targets another namespace on purpose" {
    CLONE_NAMESPACE=t2 "$SCRIPT" up --role auction

    run "$SCRIPT" clean --yes --namespace t2
    [ "$status" -eq 0 ]
    [ ! -e "$STUB_STATE/clusters/t2-auction" ]
}

@test "the cluster name is cut for a long namespace" {
    CLONE_NAMESPACE=abcdefghijklmnopqrs run "$SCRIPT" up --role supply-chain
    [ "$status" -eq 0 ]
    name="$(ls "$STUB_STATE/clusters")"
    [ "${#name}" -le 40 ]
}

@test "an unknown command or role is a usage error" {
    run "$SCRIPT" explode
    [ "$status" -eq 2 ]
    run "$SCRIPT" up --role nonsense
    [ "$status" -eq 2 ]
    run "$SCRIPT"
    [ "$status" -eq 2 ]
}

@test "down removes the generated values and helmfile of the cluster" {
    "$SCRIPT" up --role auction
    echo x >"$FIXTURE_REPO/.tools/kind/t1-auction.values.yaml"
    echo x >"$FIXTURE_REPO/.tools/kind/t1-auction.helmfile.yaml"
    echo x >"$FIXTURE_REPO/.tools/kind/t1-recruiter.values.yaml"

    run "$SCRIPT" down --role auction
    [ "$status" -eq 0 ]
    [ ! -e "$FIXTURE_REPO/.tools/kind/t1-auction.values.yaml" ]
    [ ! -e "$FIXTURE_REPO/.tools/kind/t1-auction.helmfile.yaml" ]
    [ -e "$FIXTURE_REPO/.tools/kind/t1-recruiter.values.yaml" ]
}

@test "list shows the images of this namespace by their tag and no others" {
    printf '%s\n' "ghcr.io/x/brazil-farm:kind-t1" "ghcr.io/x/brazil-farm:kind-t1-b" "ghcr.io/x/brazil-farm:latest" >"$STUB_STATE/images"

    run "$SCRIPT" list
    [ "$status" -eq 0 ]
    [[ "$output" == *"image ghcr.io/x/brazil-farm:kind-t1"* ]]
    [ "$(grep -c '^image ' <<<"$output")" -eq 1 ]
}

@test "clean --yes removes the images of the namespace and nothing else" {
    printf '%s\n' "ghcr.io/x/brazil-farm:kind-t1" "ghcr.io/x/brazil-farm:latest" >"$STUB_STATE/images"

    run "$SCRIPT" clean --yes
    [ "$status" -eq 0 ]
    [ "$(cat "$STUB_STATE/removed-images")" = "ghcr.io/x/brazil-farm:kind-t1" ]
}
