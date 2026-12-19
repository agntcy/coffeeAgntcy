#!/usr/bin/env bash
# Serves the recorded model responses of one project as a fake model proxy
# until interrupted, and prints the environment (LITELLM_PROXY_BASE_URL,
# LITELLM_PROXY_API_KEY, LLM_MODEL) that makes an application or a manual run
# of the UI ask it instead of the real model. Calls no model and needs no
# credentials.
#
# Usage: serve_proxy.bash <corto|lungo> [--port N] [--host H] [--mode modal|sample] [--seed N] [--token KEY]
#
# See .agents/skills/repo-tooling/replaying-prompt-responses/SKILL.md.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

usage() {
    echo "usage: serve_proxy.bash <corto|lungo> [--port N] [--host H] [--mode modal|sample] [--seed N] [--token KEY]" >&2
}

if [[ $# -lt 1 ]]; then
    usage
    exit 2
fi

project="$1"
shift

case "$project" in
    corto | lungo) ;;
    *)
        echo "error: unknown project '$project', expected corto or lungo" >&2
        usage
        exit 2
        ;;
esac

if [[ -x "$REPO_ROOT/.tools/bin/uv" ]]; then
    UV="$REPO_ROOT/.tools/bin/uv"
elif command -v uv >/dev/null 2>&1; then
    UV="$(command -v uv)"
else
    echo "error: uv not found - run ./scripts/setup.sh (or 'task setup') first." >&2
    exit 2
fi

project_dir="$REPO_ROOT/coffeeAGNTCY/coffee_agents/$project"
cd "$project_dir" || exit 2

PYTHONPATH="../llm_testkit/src${PYTHONPATH:+:$PYTHONPATH}" exec "$UV" run python -m llm_testkit.proxy_cli \
    tests/recordings "$@"
