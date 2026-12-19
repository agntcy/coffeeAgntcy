#!/usr/bin/env bash
# Creates, describes and removes the kind cluster of one role (a group of the
# prompt tests, the observability job, the full install) on its own docker
# network. Every resource is named from the namespace of the clone, so several
# clones run on one machine at once, and the network and every container that
# other scripts start on it (such as the fake model) carry a label with it.
#
# Usage: cluster.bash <command> [options]
#   up     [--role R]            create the network and the cluster on it
#   down   [--role R]            remove them and the containers on the network, only what carries this clone's name and label
#   env    [--role R]            print KUBECONFIG and the names
#   list                         list the resources of this namespace
#   clean  [--yes] [--namespace N]  remove every resource of the namespace, after a confirmation
# --role is one of: auction full lungo logistics observability recruiter
# supply-chain (default lungo). Exit codes: 0 done (or nothing to do), 1 a
# command failed, 2 usage error (or clean without a terminal and without --yes).
#
# The kubeconfig of a cluster is written to .tools/kind/<cluster>.kubeconfig
# inside the clone, never to ~/.kube/config. Images are loaded into the nodes
# by load_images.bash, with no registry (a registry on the host cannot be
# reached by the daemon of Docker Desktop). See
# .agents/skills/repo-tooling/testing-charts-on-kind/SKILL.md.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=scripts/lib/clone_namespace.sh
source "$REPO_ROOT/scripts/lib/clone_namespace.sh"
# shellcheck source=scripts/kind/lib.sh
source "$SCRIPT_DIR/lib.sh"

usage() {
    sed -n '2,/^set -uo/p' "${BASH_SOURCE[0]}" | sed '$d' | sed 's/^# \{0,1\}//' >&2
}

# Resolves a tool from the repo-local .tools/bin first, then PATH.
tool() {
    if [[ -x "$REPO_ROOT/.tools/bin/$1" ]]; then
        printf '%s' "$REPO_ROOT/.tools/bin/$1"
    elif command -v "$1" >/dev/null 2>&1; then
        command -v "$1"
    else
        echo "error: $1 not found - run ./scripts/setup.sh (or 'task setup') first." >&2
        return 1
    fi
}

command_name="${1:-}"
[[ $# -gt 0 ]] && shift
role="lungo"
namespace_override=""
assume_yes=0
while [[ $# -gt 0 ]]; do
    case "$1" in
        --role)
            role="${2:-}"
            shift 2 || true
            ;;
        --namespace)
            namespace_override="${2:-}"
            shift 2 || true
            ;;
        --yes)
            assume_yes=1
            shift
            ;;
        *)
            echo "error: unknown option '$1'" >&2
            usage
            exit 2
            ;;
    esac
done

case "$command_name" in
    up | down | env | list | clean) ;;
    *)
        usage
        exit 2
        ;;
esac
if ! kind_valid_role "$role"; then
    echo "error: unknown role '$role', expected one of: $KIND_ROLES" >&2
    exit 2
fi

KIND="$(tool kind)" || exit 2
DOCKER="$(tool docker)" || exit 2

if [[ -n "$namespace_override" ]]; then
    if [[ ! "$namespace_override" =~ $CLONE_NAMESPACE_PATTERN ]]; then
        echo "error: --namespace must match $CLONE_NAMESPACE_PATTERN" >&2
        exit 2
    fi
    NAMESPACE="$namespace_override"
else
    NAMESPACE="$(cd "$REPO_ROOT" && clone_namespace)" || exit 2
fi
STATE_DIR="$REPO_ROOT/.tools/kind"

use_role() {
    kind_names "$NAMESPACE" "$1"
    KUBECONFIG_FILE="$STATE_DIR/$KIND_CLUSTER.kubeconfig"
}

# 0 when the kind cluster exists.
cluster_exists() {
    grep -qx "$KIND_CLUSTER" < <("$KIND" get clusters 2>/dev/null)
}

# Prints the label of a docker network or container ("" when it has none) and
# fails when the resource does not exist.
resource_label() {
    "$DOCKER" "$1" inspect -f "{{index .Labels \"$KIND_LABEL_KEY\"}}" "$2" 2>/dev/null
}

# Prints the names of the containers of the cluster that carry this clone's
# label (the fake model and the like), one per line. Fails when the list
# cannot be read.
owned_containers() {
    local containers name label
    containers="$("$DOCKER" container ls -a --format "{{.Names}} {{.Label \"$KIND_LABEL_KEY\"}}")" || return 1
    while read -r name label; do
        [[ -n "$name" && "$label" == "$NAMESPACE" && "$name" == "$KIND_CLUSTER"-* ]] && echo "$name"
    done <<<"$containers"
    return 0
}

# Removes the cluster, the labelled containers on it and the network when this
# clone created them (label and name agree). Reports what it did not touch.
remove_owned() {
    local failed=0 label name containers
    if cluster_exists; then
        echo "removing cluster $KIND_CLUSTER"
        "$KIND" delete cluster --name "$KIND_CLUSTER" --kubeconfig "$KUBECONFIG_FILE" || failed=1
    fi
    if containers="$(owned_containers)"; then
        while read -r name; do
            [[ -n "$name" ]] || continue
            echo "removing container $name"
            "$DOCKER" container rm -f "$name" >/dev/null || failed=1
        done <<<"$containers"
    else
        echo "error: could not list the containers, none removed" >&2
        failed=1
    fi
    if label="$(resource_label network "$KIND_NETWORK")"; then
        if [[ "$label" == "$NAMESPACE" ]]; then
            echo "removing network $KIND_NETWORK"
            "$DOCKER" network rm "$KIND_NETWORK" >/dev/null || failed=1
        else
            echo "error: network $KIND_NETWORK was not created by this clone (label '$label'), left alone" >&2
            failed=1
        fi
    fi
    rm -f "$KUBECONFIG_FILE" "$STATE_DIR/$KIND_CLUSTER.values.yaml" "$STATE_DIR/$KIND_CLUSTER.helmfile.yaml"
    return "$failed"
}

cmd_up() {
    use_role "$role"
    local exists=0
    "$DOCKER" network inspect "$KIND_NETWORK" >/dev/null 2>&1 && exists=1
    cluster_exists && exists=1
    [[ -e "$KUBECONFIG_FILE" ]] && exists=1
    if [[ "$exists" -eq 1 ]]; then
        echo "error: $KIND_CLUSTER (cluster, network or kubeconfig) already exists; run 'cluster.bash down --role $role' first" >&2
        return 1
    fi

    local network_made=0 cluster_made=0
    rollback() {
        echo "rolling back" >&2
        [[ "$cluster_made" -eq 1 ]] && "$KIND" delete cluster --name "$KIND_CLUSTER" --kubeconfig "$KUBECONFIG_FILE" >/dev/null 2>&1
        [[ "$network_made" -eq 1 ]] && "$DOCKER" network rm "$KIND_NETWORK" >/dev/null 2>&1
        rm -f "$KUBECONFIG_FILE"
        return 0
    }

    echo "creating network $KIND_NETWORK"
    "$DOCKER" network create "--label=$KIND_LABEL_KEY=$NAMESPACE" "$KIND_NETWORK" >/dev/null || return 1
    network_made=1

    echo "creating cluster $KIND_CLUSTER"
    mkdir -p "$STATE_DIR"
    cluster_made=1
    if ! KIND_EXPERIMENTAL_DOCKER_NETWORK="$KIND_NETWORK" "$KIND" create cluster --name "$KIND_CLUSTER" \
        --kubeconfig "$KUBECONFIG_FILE" --wait 120s; then
        rollback
        return 1
    fi
    echo "cluster $KIND_CLUSTER is up (kubeconfig $KUBECONFIG_FILE)"
}

cmd_down() {
    use_role "$role"
    remove_owned
}

cmd_env() {
    use_role "$role"
    if ! cluster_exists; then
        echo "error: cluster $KIND_CLUSTER does not exist" >&2
        return 1
    fi
    echo "KUBECONFIG=$KUBECONFIG_FILE"
    echo "KIND_CLUSTER_NAME=$KIND_CLUSTER"
    echo "KIND_NETWORK=$KIND_NETWORK"
}

# Prints the images that build_images.bash built for this clone: labelled with
# the namespace and tagged kind-<fitted namespace>, one reference per line.
# Fails when the list cannot be read.
owned_images() {
    local fitted images ref
    fitted="$(clone_namespace_fit "$NAMESPACE" "$KIND_NAMESPACE_MAX")"
    images="$("$DOCKER" image ls --filter "label=$KIND_LABEL_KEY=$NAMESPACE" --format '{{.Repository}}:{{.Tag}}')" || return 1
    while read -r ref; do
        [[ "$ref" == *":$(kind_image_tag "$NAMESPACE")" ]] && echo "$ref"
    done <<<"$images"
    return 0
}

# Prints "<kind> <name>" for each resource of the namespace: the clusters and
# the labelled containers and networks whose names carry the namespace.
# Reads each list in full first and fails when a list cannot be read.
list_resources() {
    local clusters containers networks name label fitted
    fitted="$(clone_namespace_fit "$NAMESPACE" "$KIND_NAMESPACE_MAX")"
    clusters="$("$KIND" get clusters 2>/dev/null)" || return 1
    containers="$("$DOCKER" container ls -a --format "{{.Names}} {{.Label \"$KIND_LABEL_KEY\"}}")" || return 1
    networks="$("$DOCKER" network ls --format "{{.Name}} {{.Label \"$KIND_LABEL_KEY\"}}")" || return 1
    local known_role images ref
    images="$(owned_images)" || return 1
    for known_role in $KIND_ROLES; do
        if grep -qx "$fitted-$known_role" <<<"$clusters"; then
            echo "cluster $fitted-$known_role"
        fi
    done
    while read -r name label; do
        [[ -n "$name" && "$label" == "$NAMESPACE" && "$name" == "$fitted"-* ]] && echo "container $name"
    done <<<"$containers"
    while read -r name label; do
        [[ -n "$name" && "$label" == "$NAMESPACE" && "$name" == "$fitted"-* ]] && echo "network $name"
    done <<<"$networks"
    while read -r ref; do
        [[ -n "$ref" ]] && echo "image $ref"
    done <<<"$images"
    return 0
}

cmd_list() {
    list_resources
}

cmd_clean() {
    local resources fitted known_role
    resources="$(list_resources)" || {
        echo "error: could not list the resources, nothing removed" >&2
        return 1
    }
    if [[ -z "$resources" ]]; then
        echo "nothing of namespace $NAMESPACE found"
        return 0
    fi
    echo "$resources"
    if [[ "$assume_yes" -ne 1 ]]; then
        if [[ ! -t 0 ]]; then
            echo "error: no terminal to confirm on; pass --yes to remove these" >&2
            return 2
        fi
        local answer
        read -r -p "remove these resources of namespace $NAMESPACE? [y/N] " answer
        if [[ "$answer" != "y" && "$answer" != "Y" ]]; then
            echo "declined, nothing removed"
            return 0
        fi
    fi
    fitted="$(clone_namespace_fit "$NAMESPACE" "$KIND_NAMESPACE_MAX")"
    local failed=0
    for known_role in $KIND_ROLES; do
        if grep -qE "^(cluster|network) $fitted-$known_role\$|^container $fitted-$known_role-" <<<"$resources"; then
            use_role "$known_role"
            remove_owned || failed=1
        fi
    done
    local ref
    while read -r ref; do
        [[ -n "$ref" ]] || continue
        echo "removing image $ref"
        "$DOCKER" image rm "$ref" >/dev/null || failed=1
    done < <(grep '^image ' <<<"$resources" | cut -d' ' -f2)
    return "$failed"
}

case "$command_name" in
    up) cmd_up ;;
    down) cmd_down ;;
    env) cmd_env ;;
    list) cmd_list ;;
    clean) cmd_clean ;;
esac
exit $?
