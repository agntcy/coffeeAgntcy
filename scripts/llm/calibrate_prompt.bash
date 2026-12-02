#!/usr/bin/env bash
# Scores the recorded samples of one suggested prompt against its
# expectations and reports whether the prompt is stable (at least 95 percent
# of the samples pass). Exit code 0 stable, 1 flaky, 2 unusable input.
# Reads <project>/tests/recordings/<prompt id>.json and
# <project>/tests/prompt_cases/<prompt id>.json, and calls no model.
#
# Usage: calibrate_prompt.bash <corto|lungo> <prompt id> [--min-pass-rate R]
#
# See .agents/skills/repo-tooling/recording-prompt-responses/SKILL.md.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

usage() {
    echo "usage: calibrate_prompt.bash <corto|lungo> <prompt id> [--min-pass-rate R]" >&2
}

if [[ $# -lt 2 ]]; then
    usage
    exit 2
fi

project="$1"
prompt_id="$2"
shift 2

case "$project" in
    corto | lungo) ;;
    *)
        echo "error: unknown project '$project', expected corto or lungo" >&2
        usage
        exit 2
        ;;
esac

if ! [[ "$prompt_id" =~ ^[A-Za-z0-9_.-]+$ ]]; then
    echo "error: prompt id '$prompt_id' has characters outside [A-Za-z0-9_.-]" >&2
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

recording="tests/recordings/$prompt_id.json"
expectations="tests/prompt_cases/$prompt_id.json"
for file in "$recording" "$expectations"; do
    if [[ ! -f "$file" ]]; then
        echo "error: $project/$file not found" >&2
        exit 2
    fi
done

PYTHONPATH="../llm_testkit/src${PYTHONPATH:+:$PYTHONPATH}" exec "$UV" run python -m llm_testkit.calibrate_cli \
    --recording "$recording" --expectations "$expectations" "$@"
