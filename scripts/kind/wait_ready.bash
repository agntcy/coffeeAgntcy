#!/usr/bin/env bash
# Waits until every deployment and statefulset of the default namespace of the
# kind cluster of a role has rolled out, and names the ones that have not when
# the time runs out, with the pods of the namespace for a first diagnosis.
#
# Usage: wait_ready.bash [--role R] [--timeout SECONDS]
#   --role     the role of the cluster (default lungo)
#   --timeout  the time each workload may take (default 600)
# Exit codes: 0 ready, 1 not ready or no kubeconfig, 2 usage error.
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

role="lungo"
timeout=600
while [[ $# -gt 0 ]]; do
    case "$1" in
        --role)
            role="${2:-}"
            shift 2 || true
            ;;
        --timeout)
            timeout="${2:-}"
            shift 2 || true
            ;;
        *)
            echo "error: unknown option '$1'" >&2
            usage
            exit 2
            ;;
    esac
done

kind_valid_role "$role" || {
    echo "error: unknown role '$role'" >&2
    usage
    exit 2
}
[[ "$timeout" =~ ^[0-9]+$ ]] || {
    echo "error: --timeout takes a number of seconds" >&2
    exit 2
}

NAMESPACE="$(cd "$REPO_ROOT" && clone_namespace)" || exit 2
kind_names "$NAMESPACE" "$role"
KUBECONFIG_FILE="$REPO_ROOT/.tools/kind/$KIND_CLUSTER.kubeconfig"
if [[ ! -e "$KUBECONFIG_FILE" ]]; then
    echo "error: no kubeconfig for $KIND_CLUSTER; run cluster.bash up --role $role first" >&2
    exit 1
fi

if [[ -x "$REPO_ROOT/.tools/bin/kubectl" ]]; then
    KUBECTL="$REPO_ROOT/.tools/bin/kubectl"
elif ! KUBECTL="$(command -v kubectl)"; then
    echo "error: kubectl not found - run ./scripts/setup.sh (or 'task setup') first." >&2
    exit 2
fi
k() { "$KUBECTL" --kubeconfig "$KUBECONFIG_FILE" "$@"; }

workloads="$(k get deployments,statefulsets -o name)" || {
    echo "error: cannot list the workloads of $KIND_CLUSTER" >&2
    exit 1
}

failed=0
for workload in $workloads; do
    if ! k rollout status "$workload" "--timeout=${timeout}s"; then
        echo "not ready: $workload" >&2
        failed=1
    fi
done

if [[ "$failed" -ne 0 ]]; then
    echo "pods of $KIND_CLUSTER:" >&2
    k get pods >&2
    exit 1
fi
echo "$KIND_CLUSTER is ready"
