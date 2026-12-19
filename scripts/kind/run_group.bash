#!/usr/bin/env bash
# Runs the whole kind test of one role: creates the cluster, builds and loads
# the images, starts the fake model, installs the role, waits until it is
# ready and smoke tests it. The cluster is removed at the end, also after a
# failure, unless --keep is given. This is what CI runs for each role.
#
# Usage: run_group.bash [--role R] [--keep] [--skip-build] [--remove-images]
#   --role           the role to test (default lungo)
#   --keep           leave the cluster up, for debugging
#   --skip-build     reuse the images of an earlier build_images.bash run
#   --remove-images  remove the images from the host once they are loaded
# Exit codes: 0 passed, the exit code of the first failing step, 2 usage error.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() {
    sed -n '2,/^set -uo/p' "${BASH_SOURCE[0]}" | sed '$d' | sed 's/^# \{0,1\}//' >&2
}

role="lungo"
keep=0
skip_build=0
remove_images=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        --role)
            role="${2:-}"
            shift 2 || true
            ;;
        --keep)
            keep=1
            shift
            ;;
        --skip-build)
            skip_build=1
            shift
            ;;
        --remove-images)
            remove_images=(--remove-images)
            shift
            ;;
        *)
            echo "error: unknown option '$1'" >&2
            usage
            exit 2
            ;;
    esac
done

cluster_up=0
cleanup() {
    if [[ "$cluster_up" -eq 1 && "$keep" -ne 1 ]]; then
        "$SCRIPT_DIR/cluster.bash" down --role "$role"
    fi
}
trap cleanup EXIT

step() {
    echo "=== $* ==="
    "$@"
}

"$SCRIPT_DIR/cluster.bash" up --role "$role" || exit $?
cluster_up=1
if [[ "$skip_build" -ne 1 ]]; then
    step "$SCRIPT_DIR/build_images.bash" --role "$role" || exit $?
fi
step "$SCRIPT_DIR/load_images.bash" --role "$role" ${remove_images[@]+"${remove_images[@]}"} || exit $?
step "$SCRIPT_DIR/proxy.bash" --role "$role" || exit $?
# shellcheck source=scripts/kind/groups.sh
source "$SCRIPT_DIR/groups.sh"
if [[ " $(kind_role_images "$role" 2>/dev/null) " == *" weather-mcp-server "* ]]; then
    step "$SCRIPT_DIR/weather_stub.bash" --role "$role" || exit $?
fi
if [[ "$role" == "recruiter" ]]; then
    step "$SCRIPT_DIR/directory.bash" --role "$role" || exit $?
fi
step "$SCRIPT_DIR/install_group.bash" --role "$role" || exit $?
step "$SCRIPT_DIR/wait_ready.bash" --role "$role" || exit $?
step "$SCRIPT_DIR/smoke.bash" --role "$role" || exit $?
# The prompt of the smoke test leaves spans for the stack to hold.
if [[ " $(kind_role_infra "$role" 2>/dev/null) " == *" clickhouse "* ]]; then
    step "$SCRIPT_DIR/observability_check.bash" --role "$role" || exit $?
fi
echo "role $role passed"
