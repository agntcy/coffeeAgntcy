#!/usr/bin/env bash
# Runs the browser (Playwright) tests of one frontend. The Playwright global
# setup starts the backends in a pytest serve run and the Vite dev server, so
# this script only picks the frontend, the lungo group and the model.
#
# Usage: run_ui_tests.bash <corto|lungo> [--group G] [--env-file PATH] [-- <playwright args>]
#
# --group: the lungo page to serve (auction, logistics, recruiter, supply_chain,
#          default auction). Not accepted for corto.
# --env-file: an env file with LITELLM_PROXY_BASE_URL and LITELLM_PROXY_API_KEY
#          of the real model proxy; its contents are never printed.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

usage() {
    echo "usage: run_ui_tests.bash <corto|lungo> [--group G] [--env-file PATH] [-- <playwright args>]" >&2
}

if [[ $# -lt 1 ]]; then
    usage
    exit 2
fi

project="$1"
shift

case "$project" in
    corto) frontend_dir="$REPO_ROOT/coffeeAGNTCY/coffee_agents/corto/exchange/frontend" ;;
    lungo) frontend_dir="$REPO_ROOT/coffeeAGNTCY/coffee_agents/lungo/frontend" ;;
    *)
        echo "error: unknown project '$project', expected corto or lungo" >&2
        usage
        exit 2
        ;;
esac

group=""
env_file=""
passthrough=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        --group)
            group="${2:-}"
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
        --)
            shift
            passthrough=("$@")
            break
            ;;
        *)
            echo "error: unknown argument '$1'" >&2
            usage
            exit 2
            ;;
    esac
done

if [[ -n "$group" && "$project" != lungo ]]; then
    echo "error: --group applies to lungo only" >&2
    exit 2
fi

if [[ -n "$env_file" && ! -f "$env_file" ]]; then
    echo "error: env file not found: $env_file" >&2
    exit 2
fi

cd "$frontend_dir" || exit 2

if [[ "$project" == lungo ]]; then
    export UI_SERVE_GROUP="${group:-auction}"
fi
if [[ -n "$env_file" ]]; then
    export LLM_RECORD_ENV_FILE="$env_file"
fi

echo "running the UI tests of $project${UI_SERVE_GROUP:+ ($UI_SERVE_GROUP)}"
if [[ ${#passthrough[@]} -gt 0 ]]; then
    exec npm run test:ui -- "${passthrough[@]}"
fi
exec npm run test:ui
