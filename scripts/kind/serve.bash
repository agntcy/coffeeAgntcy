#!/usr/bin/env bash
# Serve mode of the UI tests against a kind cluster: forwards the supervisor
# of the role and the agentic workflows API to free local ports and runs
# lungo/tests/integration/ui_serve/test_serve_cluster.py, which writes the
# ready file of the serve protocol (UI_SERVE_READY_FILE, set by the Playwright
# global setup that starts this script) with those URLs and the replay control
# of the cluster's fake model, then waits for the stop. Nothing is started on
# the host besides the forwards.
#
# Usage: serve.bash [--role R]
#   --role  the role of the cluster (default lungo, which serves the auction page)
# Exit codes: the exit code of the serve test, 1 on a missing kubeconfig or
# forward, 2 on a usage error.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=scripts/lib/clone_namespace.sh
source "$REPO_ROOT/scripts/lib/clone_namespace.sh"
# shellcheck source=scripts/kind/lib.sh
source "$SCRIPT_DIR/lib.sh"
# shellcheck source=scripts/kind/groups.sh
source "$SCRIPT_DIR/groups.sh"

usage() {
    sed -n '2,/^set -uo/p' "${BASH_SOURCE[0]}" | sed '$d' | sed 's/^# \{0,1\}//' >&2
}

role="lungo"
while [[ $# -gt 0 ]]; do
    case "$1" in
        --role)
            role="${2:-}"
            shift 2 || true
            ;;
        *)
            echo "error: unknown option '$1'" >&2
            usage
            exit 2
            ;;
    esac
done

if ! target="$(kind_role_smoke "$role")"; then
    echo "error: unknown role '$role'" >&2
    usage
    exit 2
fi
read -r service port group <<<"$target"

NAMESPACE="$(cd "$REPO_ROOT" && clone_namespace)" || exit 2
kind_names "$NAMESPACE" "$role"
KUBECONFIG_FILE="$REPO_ROOT/.tools/kind/$KIND_CLUSTER.kubeconfig"
if [[ ! -e "$KUBECONFIG_FILE" ]]; then
    echo "error: no kubeconfig for $KIND_CLUSTER; run cluster.bash up --role $role first" >&2
    exit 1
fi

export PATH="$REPO_ROOT/.tools/bin:$PATH"

work="$(mktemp -d)"
pids=()
cleanup() {
    local pid
    for pid in "${pids[@]}"; do
        kill "$pid" 2>/dev/null
    done
    rm -rf "$work"
}
trap cleanup EXIT

# forward <service> <port> <name>: starts a port-forward (in this shell, so that
# cleanup can stop it) and sets FORWARD_PORT to its local port.
forward() {
    local log="$work/$3.log" _
    FORWARD_PORT=""
    kubectl --kubeconfig "$KUBECONFIG_FILE" port-forward "svc/$1" ":$2" >"$log" 2>&1 &
    pids+=("$!")
    for _ in $(seq 1 30); do
        FORWARD_PORT="$(sed -n 's/^Forwarding from 127\.0\.0\.1:\([0-9]*\) ->.*/\1/p' "$log" | head -n1)"
        [[ -n "$FORWARD_PORT" ]] && break
        sleep 1
    done
    [[ -n "$FORWARD_PORT" ]] || {
        echo "error: port-forward to $1 failed:" >&2
        cat "$log" >&2
        return 1
    }
}

forward agentic-workflows-api 9105 api || exit 1
api_port="$FORWARD_PORT"
forward "$service" "$port" group || exit 1
group_port="$FORWARD_PORT"
export UI_CLUSTER_URLS="{\"agentic_workflows\": \"http://127.0.0.1:$api_port\", \"$group\": \"http://127.0.0.1:$group_port\"}"

# The fake model of the cluster, when it runs, so that a browser test can put a recording in scope.
if proxy_address="$(docker container port "$KIND_CLUSTER-proxy" 4000/tcp 2>/dev/null | head -n1)" && [[ -n "$proxy_address" ]]; then
    export UI_CLUSTER_REPLAY="{\"url\": \"http://$proxy_address\", \"key\": \"${KIND_PROXY_TOKEN:-kind-test}\"}"
fi

export UI_SERVE_GROUP="$group"
cd "$REPO_ROOT/coffeeAGNTCY/coffee_agents/lungo" || exit 2
uv run pytest tests/integration/ui_serve/test_serve_cluster.py -p no:cacheprovider -s
