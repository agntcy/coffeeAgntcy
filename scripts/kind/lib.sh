#!/usr/bin/env bash
# shellcheck disable=SC2034  # variables are consumed by the scripts that source this file
# Shared helpers of the kind cluster scripts (see
# .agents/skills/repo-tooling/testing-charts-on-kind/SKILL.md): the names of
# the resources of one cluster, derived from the namespace of the clone, and
# the label that marks them. Source this file; it needs scripts/lib/
# clone_namespace.sh to be sourced first.

# Every network and container the scripts create carries this label with the
# namespace as its value. A label alone proves nothing (labels are inherited),
# so ownership also needs the name shape.
KIND_LABEL_KEY="io.agntcy.coffeeagntcy.clone"

# The roles a cluster can have, which end up in its name: one per group of the
# prompt tests, the observability job and the full install.
KIND_ROLES="auction full lungo logistics observability recruiter supply-chain"

# The namespace part of a resource name is cut to this length, so the longest
# name (<namespace>-supply-chain-proxy, and the kind node name that adds
# -control-plane) stays well under the 63 characters of a host name.
KIND_NAMESPACE_MAX=20

# kind_names <namespace> <role>: sets KIND_NAMESPACE, KIND_CLUSTER,
# and KIND_NETWORK from them.
kind_names() {
    KIND_NAMESPACE="$1"
    local fitted
    fitted="$(clone_namespace_fit "$1" "$KIND_NAMESPACE_MAX")"
    KIND_CLUSTER="$fitted-$2"
    KIND_NETWORK="$KIND_CLUSTER"
}

kind_valid_role() {
    local role
    for role in $KIND_ROLES; do
        [[ "$role" == "$1" ]] && return 0
    done
    return 1
}

# kind_image_ref <image> <tag>: the reference the charts use by default
# (ghcr.io/agntcy/coffee-agntcy/<image>) with the tag of the test run.
kind_image_ref() {
    echo "ghcr.io/agntcy/coffee-agntcy/$1:$2"
}

# kind_image_tag <namespace>: the tag of the images this clone builds. It names
# the namespace, so two clones that share a docker daemon never overwrite each
# other's images.
kind_image_tag() {
    echo "kind-$(clone_namespace_fit "$1" "$KIND_NAMESPACE_MAX")"
}
