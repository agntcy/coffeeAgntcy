#!/usr/bin/env bash
# Starts the Open-Meteo stub of the kind cluster of a role: a container named
# <cluster>-weather on the network of the cluster, so that the weather MCP
# server reaches it at http://<cluster>-weather:8080/v1/forecast. It runs the
# stub of the host tests (tests/integration/helpers/open_meteo_stub.py,
# standard library only) on the pinned astral/uv python image, mounted
# read-only. cluster.bash down removes it with the rest of the cluster.
#
# Usage: weather_stub.bash [--role R]
#   --role  the role of the cluster (default lungo)
# Prints OPEN_METEO_BASE.
# Exit codes: 0 serving, 1 failed, 2 usage error.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=scripts/lib/clone_namespace.sh
source "$REPO_ROOT/scripts/lib/clone_namespace.sh"
# shellcheck source=scripts/kind/lib.sh
source "$SCRIPT_DIR/lib.sh"

STUB_PORT=8080
STUB_FILE="$REPO_ROOT/coffeeAGNTCY/coffee_agents/lungo/tests/integration/helpers/open_meteo_stub.py"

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

kind_valid_role "$role" || {
    echo "error: unknown role '$role'" >&2
    usage
    exit 2
}

NAMESPACE="$(cd "$REPO_ROOT" && clone_namespace)" || exit 2
kind_names "$NAMESPACE" "$role"
STUB_CONTAINER="$KIND_CLUSTER-weather"

if [[ -x "$REPO_ROOT/.tools/bin/docker" ]]; then
    DOCKER="$REPO_ROOT/.tools/bin/docker"
elif ! DOCKER="$(command -v docker)"; then
    echo "error: docker not found" >&2
    exit 2
fi

# The last line of uv-image.txt is "<uv version> sha256:<digest>".
read -r uv_version uv_digest < <(grep -v '^#' "$REPO_ROOT/scripts/lib/uv-image.txt" | tail -n1)
image="astral/uv:$uv_version-python3.13-trixie-slim@$uv_digest"

if "$DOCKER" container inspect "$STUB_CONTAINER" >/dev/null 2>&1; then
    echo "error: container $STUB_CONTAINER already exists; run cluster.bash down --role $role first" >&2
    exit 1
fi

if ! "$DOCKER" run -d --name "$STUB_CONTAINER" --network "$KIND_NETWORK" \
    "--label=$KIND_LABEL_KEY=$NAMESPACE" \
    -v "$STUB_FILE:/stub/open_meteo_stub.py:ro" \
    --entrypoint python \
    "$image" /stub/open_meteo_stub.py --host 0.0.0.0 --port "$STUB_PORT" >/dev/null; then
    echo "error: starting $STUB_CONTAINER failed" >&2
    exit 1
fi

serving=0
for _ in $(seq 1 30); do
    if grep -q "^serving " < <("$DOCKER" logs "$STUB_CONTAINER" 2>&1); then
        serving=1
        break
    fi
    sleep 1
done
if [[ "$serving" -ne 1 ]]; then
    echo "error: $STUB_CONTAINER did not start serving; its log:" >&2
    "$DOCKER" logs "$STUB_CONTAINER" >&2 2>&1
    "$DOCKER" container rm -f "$STUB_CONTAINER" >/dev/null 2>&1
    exit 1
fi

echo "export OPEN_METEO_BASE=http://$STUB_CONTAINER:$STUB_PORT/v1/forecast"
