#!/usr/bin/env bash
# Runs the browser (Playwright) tests of one frontend. The Playwright global
# setup starts the backends in a pytest serve run and the Vite dev server, so
# this script only picks the frontend, the lungo group and the model.
#
# Usage: run_ui_tests.bash <corto|lungo> [--backend fake|real] [--group G] [--env-file PATH] [--cluster ROLE] [-- <playwright args>]
#
# --backend: the model the pages talk to, the same choice as the backend tests
#          (llm_testkit.backend). fake replays the recordings with no model and
#          no credentials; real needs --env-file. Without it the choice is
#          the usual one: LLM_TEST_BACKEND, then CI, then the credentials found.
# --group: the lungo page to serve (auction, logistics, recruiter, supply_chain,
#          default auction). Not accepted for corto.
# --cluster: serve the page from the kind cluster of this role (scripts/kind/
#          serve.bash) instead of agents started on the host; the group is the
#          one of the role, and the model is the cluster's fake proxy. Lungo
#          only, not together with --group.
# --env-file: an env file with LITELLM_PROXY_BASE_URL and LITELLM_PROXY_API_KEY
#          of the real model proxy; its contents are never printed. With
#          --backend real its values are exported to the run.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

usage() {
    echo "usage: run_ui_tests.bash <corto|lungo> [--backend fake|real] [--group G] [--env-file PATH] [--cluster ROLE] [-- <playwright args>]" >&2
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

backend=""
group=""
env_file=""
cluster=""
passthrough=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        --backend)
            backend="${2:-}"
            shift 2 || {
                usage
                exit 2
            }
            ;;
        --group)
            group="${2:-}"
            shift 2 || {
                usage
                exit 2
            }
            ;;
        --cluster)
            cluster="${2:-}"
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

if [[ -n "$cluster" ]]; then
    if [[ "$project" != lungo || -n "$group" ]]; then
        echo "error: --cluster applies to lungo only and replaces --group" >&2
        exit 2
    fi
    case "$cluster" in
        auction | full | lungo | observability) group="auction" ;;
        logistics | recruiter) group="$cluster" ;;
        supply-chain) group="supply_chain" ;;
        *)
            echo "error: unknown cluster role '$cluster'" >&2
            usage
            exit 2
            ;;
    esac
    export UI_CLUSTER_ROLE="$cluster"
fi

if [[ -n "$env_file" && ! -f "$env_file" ]]; then
    echo "error: env file not found: $env_file" >&2
    exit 2
fi

case "$backend" in
    "" | fake) ;;
    real)
        if [[ -z "$env_file" ]]; then
            echo "error: --backend real needs --env-file" >&2
            exit 2
        fi
        ;;
    *)
        echo "error: unknown backend '$backend', expected fake or real" >&2
        usage
        exit 2
        ;;
esac

cd "$frontend_dir" || exit 2

if [[ -n "$backend" ]]; then
    export LLM_TEST_BACKEND="$backend"
fi
if [[ "$backend" == real ]]; then
    set -a
    # shellcheck source=/dev/null
    . "$env_file"
    set +a
fi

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
