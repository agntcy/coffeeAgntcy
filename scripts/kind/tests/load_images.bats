#!/usr/bin/env bats
# Tests of scripts/kind/load_images.bash against stubs of docker and kind.

load 'stubs.bash'

setup() {
    stubs_install
    FIXTURE_REPO="$BATS_TEST_TMPDIR/repo"
    mkdir -p "$FIXTURE_REPO/scripts/kind" "$FIXTURE_REPO/scripts/lib"
    cp "$BATS_TEST_DIRNAME/../load_images.bash" "$BATS_TEST_DIRNAME/../lib.sh" "$BATS_TEST_DIRNAME/../groups.sh" "$BATS_TEST_DIRNAME/../cluster.bash" "$FIXTURE_REPO/scripts/kind/"
    cp "$BATS_TEST_DIRNAME/../../lib/clone_namespace.sh" "$FIXTURE_REPO/scripts/lib/"
    chmod +x "$FIXTURE_REPO/scripts/kind/load_images.bash" "$FIXTURE_REPO/scripts/kind/cluster.bash"
    SCRIPT="$FIXTURE_REPO/scripts/kind/load_images.bash"
    export CLONE_NAMESPACE=t1
    echo "network=t1-auction" >"$STUB_STATE/clusters/t1-auction"
}

@test "streams every image of the role into the node of the cluster as the platform of the daemon" {
    run "$SCRIPT" --role auction
    [ "$status" -eq 0 ]
    [ "$(grep -c '^docker save --platform linux/arm64 ghcr.io/agntcy/coffee-agntcy/' "$STUB_STATE/calls.log")" -eq 7 ]
    grep -q "^docker save --platform linux/arm64 ghcr.io/agntcy/coffee-agntcy/brazil-farm:kind-t1" "$STUB_STATE/calls.log"
    [ "$(grep -c '^docker exec -i --privileged t1-auction-control-plane ctr --namespace=k8s.io images import --digests --snapshotter=overlayfs -' "$STUB_STATE/calls.log")" -eq 7 ]
}

@test "--images loads only those, with the tag given" {
    run "$SCRIPT" --role auction --images brazil-farm --tag mytag
    [ "$status" -eq 0 ]
    [ "$(grep -c '^docker save' "$STUB_STATE/calls.log")" -eq 1 ]
    grep -q "^docker save --platform linux/arm64 ghcr.io/agntcy/coffee-agntcy/brazil-farm:mytag" "$STUB_STATE/calls.log"
}

@test "an image that was not built is an error that names it" {
    touch "$STUB_STATE/missing-image"
    run "$SCRIPT" --role auction
    [ "$status" -eq 1 ]
    [[ "$output" == *"build_images.bash"* ]]
    ! grep -q '^docker save' "$STUB_STATE/calls.log"
}

@test "a missing cluster is an error" {
    rm "$STUB_STATE/clusters/t1-auction"
    run "$SCRIPT" --role auction
    [ "$status" -eq 1 ]
    [[ "$output" == *"cluster"* ]]
}

@test "an unknown role is a usage error" {
    run "$SCRIPT" --role nonsense
    [ "$status" -eq 2 ]
}
