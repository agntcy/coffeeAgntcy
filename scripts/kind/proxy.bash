#!/usr/bin/env bash
# Starts the fake model proxy of the kind cluster of a role: a container
# named <cluster>-proxy on the network of the cluster, so that the pods reach
# it by name at http://<cluster>-proxy:4000. It serves the recordings of the
# lungo suggested prompt tests with llm_testkit (standard library only) on the
# pinned astral/uv python image, with the recordings and the testkit mounted
# read-only. cluster.bash down removes it with the rest of the cluster.
#
# Usage: proxy.bash [--role R] [--token KEY]
#   --role   the role of the cluster (default lungo)
#   --token  the API key it accepts (default kind-test)
# Prints LITELLM_PROXY_BASE_URL, LITELLM_PROXY_API_KEY and LLM_MODEL for the
# services, and LITELLM_PROXY_HOST_URL (the port published on 127.0.0.1) for
# a client on the host.
# Exit codes: 0 serving, 1 failed, 2 usage error.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=scripts/lib/clone_namespace.sh
source "$REPO_ROOT/scripts/lib/clone_namespace.sh"
# shellcheck source=scripts/kind/lib.sh
source "$SCRIPT_DIR/lib.sh"

PROXY_PORT=4000
AGENTS_DIR="$REPO_ROOT/coffeeAGNTCY/coffee_agents"

usage() {
    sed -n '2,/^set -uo/p' "${BASH_SOURCE[0]}" | sed '$d' | sed 's/^# \{0,1\}//' >&2
}

role="lungo"
token="kind-test"
while [[ $# -gt 0 ]]; do
    case "$1" in
        --role)
            role="${2:-}"
            shift 2 || true
            ;;
        --token)
            token="${2:-}"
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
PROXY_CONTAINER="$KIND_CLUSTER-proxy"

if [[ -x "$REPO_ROOT/.tools/bin/docker" ]]; then
    DOCKER="$REPO_ROOT/.tools/bin/docker"
elif ! DOCKER="$(command -v docker)"; then
    echo "error: docker not found" >&2
    exit 2
fi

# The last line of uv-image.txt is "<uv version> sha256:<digest>".
read -r uv_version uv_digest < <(grep -v '^#' "$REPO_ROOT/scripts/lib/uv-image.txt" | tail -n1)
image="astral/uv:$uv_version-python3.13-trixie-slim@$uv_digest"

if "$DOCKER" container inspect "$PROXY_CONTAINER" >/dev/null 2>&1; then
    echo "error: container $PROXY_CONTAINER already exists; run cluster.bash down --role $role first" >&2
    exit 1
fi

if ! "$DOCKER" run -d --name "$PROXY_CONTAINER" --network "$KIND_NETWORK" \
    "--label=$KIND_LABEL_KEY=$NAMESPACE" \
    -p "127.0.0.1::$PROXY_PORT" \
    -v "$AGENTS_DIR/lungo/tests/recordings:/recordings:ro" \
    -v "$AGENTS_DIR/llm_testkit/src:/testkit:ro" \
    -e PYTHONPATH=/testkit --entrypoint python \
    "$image" -m llm_testkit.proxy_cli /recordings --host 0.0.0.0 --port "$PROXY_PORT" --token "$token" --log-requests >/dev/null; then
    echo "error: starting $PROXY_CONTAINER failed" >&2
    exit 1
fi

serving=0
for _ in $(seq 1 30); do
    if grep -q "^replaying " < <("$DOCKER" logs "$PROXY_CONTAINER" 2>&1); then
        serving=1
        break
    fi
    sleep 1
done
if [[ "$serving" -ne 1 ]]; then
    echo "error: $PROXY_CONTAINER did not start serving; its log:" >&2
    "$DOCKER" logs "$PROXY_CONTAINER" >&2 2>&1
    "$DOCKER" container rm -f "$PROXY_CONTAINER" >/dev/null 2>&1
    exit 1
fi

model="$(cat "$AGENTS_DIR"/lungo/tests/recordings/*.json | grep -o -m1 '"model": *"[^"]*"' | head -n1 | sed 's/.*: *"\(.*\)"/\1/')"
echo "export LITELLM_PROXY_BASE_URL=http://$PROXY_CONTAINER:$PROXY_PORT"
echo "export LITELLM_PROXY_API_KEY=$token"
echo "export LLM_MODEL=$model"
# The same proxy for a client on the host (the browser tests scope its recordings).
host_address="$("$DOCKER" container port "$PROXY_CONTAINER" "$PROXY_PORT/tcp" | head -n1)"
echo "export LITELLM_PROXY_HOST_URL=http://$host_address"
