#!/usr/bin/env bats
# Tests of scripts/kind/build_images.bash against a stub of docker, with the
# real workflow file as the source of the build arguments of each image.

load 'stubs.bash'

setup() {
    stubs_install
    FIXTURE_REPO="$BATS_TEST_TMPDIR/repo"
    mkdir -p "$FIXTURE_REPO/scripts/kind" "$FIXTURE_REPO/scripts/lib" "$FIXTURE_REPO/.github/workflows"
    cp "$BATS_TEST_DIRNAME/../build_images.bash" "$BATS_TEST_DIRNAME/../lib.sh" "$BATS_TEST_DIRNAME/../groups.sh" "$FIXTURE_REPO/scripts/kind/"
    cp "$BATS_TEST_DIRNAME/../../lib/clone_namespace.sh" "$FIXTURE_REPO/scripts/lib/"
    cp "$BATS_TEST_DIRNAME/../../../.github/workflows/docker-build-push.yaml" "$FIXTURE_REPO/.github/workflows/"
    chmod +x "$FIXTURE_REPO/scripts/kind/build_images.bash"
    SCRIPT="$FIXTURE_REPO/scripts/kind/build_images.bash"
    export CLONE_NAMESPACE=t1
}

build_lines() {
    grep "^docker build" "$STUB_STATE/calls.log"
}

@test "builds each image of the role with the build arguments the workflow gives it" {
    run "$SCRIPT" --role auction
    [ "$status" -eq 0 ]

    run build_lines
    [ "$(wc -l <<<"$output")" -eq 7 ]
    [[ "$output" == *"-f docker/Dockerfile.python-agent"*"--build-arg APP_NAME=brazil-farm"*"--build-arg AGENT_SCRIPT=agents/farms/brazil/farm_server.py"* ]]
    [[ "$output" == *"--build-arg AGENT_SCRIPT=-m api.agentic_workflows.server"* ]]
    [[ "$output" == *"--build-arg PROJECT_PATH=coffeeAGNTCY/coffee_agents/lungo"* ]]
}

@test "tags the images with the namespace tag and labels them with the namespace" {
    run "$SCRIPT" --role auction
    [ "$status" -eq 0 ]
    grep "^docker build" "$STUB_STATE/calls.log" | grep -q -- "-t ghcr.io/agntcy/coffee-agntcy/brazil-farm:kind-t1"
    grep "^docker build" "$STUB_STATE/calls.log" | grep -q -- "--label io.agntcy.coffeeagntcy.clone=t1"
}

@test "builds for the platform of the daemon" {
    run "$SCRIPT" --role auction
    grep "^docker build" "$STUB_STATE/calls.log" | grep -q -- "--platform linux/arm64"
}

@test "the recruiter image builds the dirctl stage" {
    run "$SCRIPT" --images recruiter
    [ "$status" -eq 0 ]
    run build_lines
    [[ "$output" == *"--target agent-with-dirctl"* ]]
    [[ "$output" == *"--build-arg PROJECT_PATH=coffeeAGNTCY/coffee_agents/recruiter"* ]]
}

@test "the UI image builds from its own Dockerfile" {
    run "$SCRIPT" --images lungo-ui
    [ "$status" -eq 0 ]
    run build_lines
    [[ "$output" == *"-f docker/Dockerfile.ui"* ]]
    [[ "$output" != *"--target"* ]]
}

@test "--tag overrides the tag" {
    run "$SCRIPT" --images brazil-farm --tag mytag
    [ "$status" -eq 0 ]
    build_lines | grep -q -- "-t ghcr.io/agntcy/coffee-agntcy/brazil-farm:mytag"
}

@test "a failed build stops and names the image" {
    touch "$STUB_STATE/fail-build"
    run "$SCRIPT" --images brazil-farm,vietnam-farm
    [ "$status" -eq 1 ]
    [[ "$output" == *"brazil-farm"* ]]
    [ "$(build_lines | wc -l)" -eq 1 ]
}

@test "an image the workflow does not build is an error before anything is built" {
    run "$SCRIPT" --images nonsense
    [ "$status" -eq 2 ]
    [[ "$output" == *"nonsense"* ]]
    ! grep -q "^docker build" "$STUB_STATE/calls.log" 2>/dev/null
}

@test "an unknown role is a usage error" {
    run "$SCRIPT" --role nonsense
    [ "$status" -eq 2 ]
}

@test "the default role builds every image" {
    run "$SCRIPT"
    [ "$status" -eq 0 ]
    [ "$(build_lines | wc -l)" -eq 18 ]
}
