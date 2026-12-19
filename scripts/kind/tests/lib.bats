#!/usr/bin/env bats
# Unit tests for scripts/kind/lib.sh: the names of the resources of one cluster.

load '../../lib/clone_namespace.sh'
load '../lib.sh'

@test "the names of a cluster derive from the namespace and the role" {
    kind_names t1 auction
    [ "$KIND_NAMESPACE" = "t1" ]
    [ "$KIND_CLUSTER" = "t1-auction" ]
    [ "$KIND_NETWORK" = "t1-auction" ]
}

@test "a long namespace is cut in the names but kept in KIND_NAMESPACE" {
    kind_names coffeeagntcy-892-suggested-prompt-e2e supply-chain
    [ "$KIND_NAMESPACE" = "coffeeagntcy-892-suggested-prompt-e2e" ]
    [ "${#KIND_CLUSTER}" -le 40 ]
    [[ "$KIND_CLUSTER" == *-supply-chain ]]
}

@test "two long namespaces that share their start get different names" {
    kind_names coffeeagntcy-892-suggested-prompt-e2e auction
    first="$KIND_CLUSTER"
    kind_names coffeeagntcy-893-suggested-prompt-e2e auction
    [ "$first" != "$KIND_CLUSTER" ]
}

@test "every role is valid and an unknown one is not" {
    local role
    for role in auction full lungo logistics observability recruiter supply-chain; do
        kind_valid_role "$role"
    done
    ! kind_valid_role nonsense
    ! kind_valid_role ""
}

@test "an image reference carries the CI repository and the tag" {
    [ "$(kind_image_ref brazil-farm kind-t1)" = "ghcr.io/agntcy/coffee-agntcy/brazil-farm:kind-t1" ]
}

@test "the default tag names the namespace, cut like the other names" {
    [ "$(kind_image_tag t1)" = "kind-t1" ]
    run kind_image_tag coffeeagntcy-892-suggested-prompt-e2e
    [ "${#output}" -le 30 ]
    [[ "$output" == kind-* ]]
}
