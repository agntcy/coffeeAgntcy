#!/usr/bin/env bash
# Checks the observability stack of the kind cluster of a role that has ClickHouse
# and Grafana (observability, full, lungo), after smoke.bash sent a prompt through
# the services: ClickHouse holds spans in otel_traces for the services, the
# ClickHouse datasource of Grafana reports healthy through the API of Grafana,
# and the provisioned dashboard exists.
#
# Usage: observability_check.bash [--role R] [--timeout SECONDS]
#   --role     the role of the cluster (default observability)
#   --timeout  how long to wait for each of the checks (default 180)
# Exit codes: 0 all checks passed, 1 a check failed or no kubeconfig, 2 usage error.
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

role="observability"
timeout_seconds=180
while [[ $# -gt 0 ]]; do
    case "$1" in
        --role)
            role="${2:-}"
            shift 2 || true
            ;;
        --timeout)
            timeout_seconds="${2:-}"
            shift 2 || true
            ;;
        *)
            echo "error: unknown option '$1'" >&2
            usage
            exit 2
            ;;
    esac
done

if ! infra="$(kind_role_infra "$role")"; then
    echo "error: unknown role '$role'" >&2
    usage
    exit 2
fi
if [[ " $infra " != *" clickhouse "* || " $infra " != *" grafana "* ]]; then
    echo "error: role '$role' has no ClickHouse and Grafana" >&2
    usage
    exit 2
fi

# The names the local-cluster chart gives its parts, and the datasource and the
# dashboard that grafana-values.yaml provisions.
CLICKHOUSE_SELECTOR="app.kubernetes.io/name=clickhouse"
GRAFANA_SERVICE="svc/lungo-local-cluster-grafana"
GRAFANA_PORT=80
DATASOURCE_UID="clickhouse-ds"
DASHBOARD_UID="lungo-dashboard"

NAMESPACE="$(cd "$REPO_ROOT" && clone_namespace)" || exit 2
kind_names "$NAMESPACE" "$role"
KUBECONFIG_FILE="$REPO_ROOT/.tools/kind/$KIND_CLUSTER.kubeconfig"
if [[ ! -e "$KUBECONFIG_FILE" ]]; then
    echo "error: no kubeconfig for $KIND_CLUSTER; run cluster.bash up --role $role first" >&2
    exit 1
fi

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
KUBECTL="$(tool kubectl)" || exit 2
CURL="$(tool curl)" || exit 2

work="$(mktemp -d)"
forward_pid=""
cleanup() {
    [[ -n "$forward_pid" ]] && kill "$forward_pid" 2>/dev/null
    rm -rf "$work"
}
trap cleanup EXIT

kubectl_cluster() {
    "$KUBECTL" --kubeconfig "$KUBECONFIG_FILE" "$@"
}

# Runs a command until it succeeds or the time is up.
retry() {
    local deadline=$((SECONDS + timeout_seconds))
    while :; do
        "$@" && return 0
        [[ $SECONDS -lt $deadline ]] || return 1
        sleep 3
    done
}

clickhouse_pod=""
spans_of_services() {
    [[ -n "$clickhouse_pod" ]] ||
        clickhouse_pod="$(kubectl_cluster get pods -l "$CLICKHOUSE_SELECTOR" -o name 2>/dev/null | head -n1)"
    [[ -n "$clickhouse_pod" ]] || return 1
    local rows
    rows="$(kubectl_cluster exec "$clickhouse_pod" -- clickhouse-client --user admin --password admin \
        --query "SELECT count() FROM default.otel_traces WHERE ServiceName LIKE 'lungo%'" 2>/dev/null)" || return 1
    [[ "$rows" =~ ^[0-9]+$ && "$rows" -gt 0 ]] && echo "$rows" >"$work/rows"
}

if ! retry spans_of_services; then
    echo "error: no spans of the lungo services in otel_traces after ${timeout_seconds}s" >&2
    exit 1
fi
echo "ok: otel_traces holds $(cat "$work/rows") spans of the lungo services"

kubectl_cluster port-forward "$GRAFANA_SERVICE" ":$GRAFANA_PORT" >"$work/forward.log" 2>&1 &
forward_pid=$!
local_port=""
for _ in $(seq 1 30); do
    local_port="$(sed -n 's/^Forwarding from 127\.0\.0\.1:\([0-9]*\) ->.*/\1/p' "$work/forward.log" | head -n1)"
    [[ -n "$local_port" ]] && break
    sleep 1
done
if [[ -z "$local_port" ]]; then
    echo "error: port-forward to $GRAFANA_SERVICE failed:" >&2
    cat "$work/forward.log" >&2
    exit 1
fi
base="http://127.0.0.1:$local_port"

datasource_healthy() {
    "$CURL" -s --max-time 10 "$base/api/datasources/uid/$DATASOURCE_UID/health" >"$work/health.json" 2>/dev/null &&
        python3 -I -c '
import json, sys
sys.exit(0 if json.load(open(sys.argv[1])).get("status") == "OK" else 1)
' "$work/health.json"
}
if ! retry datasource_healthy; then
    echo "error: the datasource $DATASOURCE_UID of Grafana is not healthy: $(head -c 300 "$work/health.json" 2>/dev/null)" >&2
    exit 1
fi
echo "ok: the datasource $DATASOURCE_UID of Grafana is healthy"

dashboard_exists() {
    [[ "$("$CURL" -s -o "$work/dashboard.json" -w '%{http_code}' --max-time 10 "$base/api/dashboards/uid/$DASHBOARD_UID" 2>/dev/null)" == "200" ]]
}
if ! retry dashboard_exists; then
    echo "error: the dashboard $DASHBOARD_UID does not exist in Grafana" >&2
    exit 1
fi
echo "ok: the dashboard $DASHBOARD_UID exists in Grafana"
