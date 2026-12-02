#!/usr/bin/env bash
# Records samples of one suggested prompt through the real model: runs the
# project's prompt test with `--llm-record N` (default 100), which starts the
# recording proxy, has the test send its prompt N times and saves one recording per prompt under
# <project>/tests/recordings/. The real model proxy comes from an env file
# (LITELLM_PROXY_BASE_URL and LITELLM_PROXY_API_KEY); its contents are never
# printed. Costs real model calls, so it is a deliberate manual action and
# never runs in CI.
#
# Usage: record_prompt.bash <corto|lungo> <test selector> [--samples N] [--env-file PATH]
#
# The selector is a pytest -k expression naming the prompt, for example the
# prompt identifier. See .agents/skills/repo-tooling/recording-prompt-responses/SKILL.md.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

usage() {
    echo "usage: record_prompt.bash <corto|lungo> <test selector> [--samples N] [--env-file PATH]" >&2
}

if [[ $# -lt 2 ]]; then
    usage
    exit 2
fi

project="$1"
selector="$2"
shift 2

case "$project" in
    corto | lungo) ;;
    *)
        echo "error: unknown project '$project', expected corto or lungo" >&2
        usage
        exit 2
        ;;
esac

samples=100
env_file=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --samples)
            samples="${2:-}"
            shift 2 || {
                usage
                exit 2
            }
            ;;
        --env-file)
            env_file="${2:-}"
            shift 2 || {
                usage
                exit 2
            }
            ;;
        *)
            echo "error: unknown argument '$1'" >&2
            usage
            exit 2
            ;;
    esac
done

if ! [[ "$samples" =~ ^[1-9][0-9]*$ ]]; then
    echo "error: --samples must be a positive integer, got '$samples'" >&2
    exit 2
fi

if [[ -n "$env_file" && ! -f "$env_file" ]]; then
    echo "error: env file not found: $env_file" >&2
    exit 2
fi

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

if [[ -n "$env_file" ]]; then
    export LLM_RECORD_ENV_FILE="$env_file"
fi

echo "recording $samples sample(s) of '$selector' in $project"
exec "$UV" run pytest tests/integration/llm -k "$selector" --llm-record "$samples" -p no:cacheprovider
