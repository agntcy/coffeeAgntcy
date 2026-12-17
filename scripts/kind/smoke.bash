#!/usr/bin/env bash
# Smoke test of the kind cluster of a role: forwards the supervisor service of
# the role to a free local port, waits until it reports healthy, asks it the
# first suggested prompt of its supervisor (answered by the fake model through
# the recorded responses) and requires HTTP 200 with a non-empty response.
#
# Usage: smoke.bash [--role R] [--health-timeout SECONDS] [--prompt-timeout SECONDS]
#   --role             the role of the cluster (default lungo)
#   --health-timeout   how long to wait for /health (default 120)
#   --prompt-timeout   how long the prompt may take (default 300)
# Exit codes: 0 answered, 1 not healthy, not answered or no kubeconfig, 2 usage error.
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
health_timeout=120
prompt_timeout=300
while [[ $# -gt 0 ]]; do
    case "$1" in
        --role)
            role="${2:-}"
            shift 2 || true
            ;;
        --health-timeout)
            health_timeout="${2:-}"
            shift 2 || true
            ;;
        --prompt-timeout)
            prompt_timeout="${2:-}"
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
read -r service port supervisor <<<"$target"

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

prompt_file="$REPO_ROOT/coffeeAGNTCY/coffee_agents/lungo/agents/supervisors/$supervisor/suggested_prompts.json"
prompt="$(python3 -I -c '
import json, sys
data = json.load(open(sys.argv[1]))
for items in data.values():
    if items:
        print(items[0]["prompt"])
        break
' "$prompt_file")" || {
    echo "error: no suggested prompt in $prompt_file" >&2
    exit 1
}

work="$(mktemp -d)"
forward_pid=""
forward_log=""
forward_count=0
cleanup() {
    [[ -n "$forward_pid" ]] && kill "$forward_pid" 2>/dev/null
    rm -rf "$work"
}
trap cleanup EXIT

# start_forward: forwards the service to a free local port. Sets forward_pid
# and base. kubectl ends a forward as soon as one connection finds nothing
# listening in the pod ("lost connection to pod"), which happens when the
# first request comes before the supervisor serves, so ensure_forward starts
# it again whenever it has ended.
start_forward() {
    [[ -n "$forward_pid" ]] && kill "$forward_pid" 2>/dev/null
    # Each forward writes its own log: reading the port from a log that a
    # restarted forward truncates races with that truncation and can return
    # the port of the forward that just ended.
    forward_count=$((forward_count + 1))
    forward_log="$work/forward.$forward_count.log"
    "$KUBECTL" --kubeconfig "$KUBECONFIG_FILE" port-forward "svc/$service" ":$port" >"$forward_log" 2>&1 &
    forward_pid=$!
    local_port=""
    for _ in $(seq 1 30); do
        local_port="$(sed -n 's/^Forwarding from 127\.0\.0\.1:\([0-9]*\) ->.*/\1/p' "$forward_log" | head -n1)"
        [[ -n "$local_port" ]] && break
        sleep 1
    done
    if [[ -z "$local_port" ]]; then
        echo "error: port-forward to $service failed:" >&2
        cat "$forward_log" >&2
        exit 1
    fi
    base="http://127.0.0.1:$local_port"
}

ensure_forward() {
    # A forward that kubectl has ended says so in its log, even before bash
    # has noticed the exit.
    if ! kill -0 "$forward_pid" 2>/dev/null || grep -q 'lost connection to pod' "$forward_log"; then
        echo "port-forward to $service ended, starting it again" >&2
        start_forward
        echo "port-forward to $service: $base" >&2
    fi
}

base=""
start_forward
healthy=0
health_code=""
deadline=$((SECONDS + health_timeout))
while [[ $SECONDS -lt $deadline ]]; do
    ensure_forward
    health_code="$("$CURL" -s -o /dev/null -w '%{http_code}' --max-time 5 "$base/health" 2>/dev/null)"
    if [[ "$health_code" == "200" ]]; then
        healthy=1
        break
    fi
    sleep 2
done
if [[ "$healthy" -ne 1 ]]; then
    echo "error: $service is not healthy after ${health_timeout}s" >&2
    # Show what a run on a CI runner needs to tell a dead port-forward from a
    # service that does not answer: the forward's own log, and one more
    # request with its verbose output.
    echo "last health status: ${health_code:-none}, forwarding $base" >&2
    echo "port-forward log:" >&2
    cat "$forward_log" >&2
    echo "last request:" >&2
    "$CURL" -sS -v -o /dev/null --max-time 5 "$base/health" 2>&1 | sed 's/^/  /' >&2 || true
    exit 1
fi

body="$(python3 -I -c 'import json, sys; print(json.dumps({"prompt": sys.argv[1]}))' "$prompt")"
# A supervisor answers /health before its graph is built and then refuses
# prompts with 503 "Service initializing": ask again for as long as health took.
deadline=$((SECONDS + health_timeout))
while :; do
    ensure_forward
    code="$("$CURL" -s -o "$work/answer.json" -w '%{http_code}' --max-time "$prompt_timeout" \
        -X POST -H 'content-type: application/json' -d "$body" "$base/agent/prompt")"
    [[ "$code" == "503" && $SECONDS -lt $deadline ]] || break
    sleep 3
done
if [[ "$code" != "200" ]]; then
    echo "error: $service answered the prompt with HTTP $code" >&2
    cat "$work/answer.json" >&2 2>/dev/null
    exit 1
fi
if ! python3 -I -c '
import json, sys
response = json.load(open(sys.argv[1])).get("response")
sys.exit(0 if response else 1)
' "$work/answer.json"; then
    echo "error: $service answered the prompt with an empty response" >&2
    exit 1
fi
echo "ok: $service answered: $(head -c 300 "$work/answer.json")"
