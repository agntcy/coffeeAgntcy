#!/usr/bin/env bash
# Runs every bats test anywhere in the repository (see
# .agents/rules/quality/bash-script-testing.md) and fails if any of them
# do. Discovers every tests/ directory repo-wide (the same set
# check_bash_test_coverage.bash's SCAN_DIR=. covers) rather than
# hardcoding scripts/, so a test added under any other subproject (e.g.
# coffeeAGNTCY/coffee_agents/lungo/scripts/tests/) is actually run here,
# not just required to exist by the coverage audit. Resolves bats from
# the repo-local toolchain first so this also works before `source
# scripts/env.sh` has been run, the same way lint_shell.bash/
# lint_workflows.bash already resolve shellcheck/shfmt/actionlint.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
cd "$REPO_ROOT" || exit 2

# Overridable so this script's own test can force the PATH-mocked `bats`
# to take priority over this machine's real .tools/bats/bin/bats, the
# same way SCAN_DIR does for check_bash_test_coverage.bash's own test.
: "${TOOLS_BIN_DIR:=$REPO_ROOT/.tools/bats/bin}"

resolve_tool() {
    local name="$1"
    local local_bin="$TOOLS_BIN_DIR/$1"
    if [[ -x "$local_bin" ]]; then
        echo "$local_bin"
        return 0
    fi
    if command -v "$name" >/dev/null 2>&1; then
        command -v "$name"
        return 0
    fi
    echo "error: $name not found. Run ./scripts/setup.sh and 'source scripts/env.sh' first." >&2
    return 2
}

BATS_BIN="$(resolve_tool bats)"

mapfile -t test_dirs < <(find . \
    \( -path "*/node_modules" -o -path "*/.venv" -o -path "*/.git" -o -path "*/.tools" \) -prune -o \
    -type d -name tests -print | sort)

if [[ ${#test_dirs[@]} -eq 0 ]]; then
    echo "no tests/ directories found"
    exit 0
fi

# Every .bats file runs in its own bats process, up to BATS_JOBS at once
# (default: the CPU count, at most 8), because most of the suite's time is
# spent waiting on process starts, not computing. bats' own --jobs needs
# GNU parallel, which this repo does not install. Each file's output is
# kept and printed in file order once all have finished, so parallel runs
# never interleave.
if [[ -n "${BATS_JOBS:-}" ]]; then
    if [[ ! "$BATS_JOBS" =~ ^[1-9][0-9]*$ ]]; then
        echo "error: BATS_JOBS must be a positive integer, got '$BATS_JOBS'" >&2
        exit 2
    fi
    jobs="$BATS_JOBS"
else
    jobs="$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)"
    ((jobs > 8)) && jobs=8
    ((jobs < 1)) && jobs=1
fi

mapfile -d '' -t test_files < <(find "${test_dirs[@]}" -type f -name '*.bats' -print0 | sort -z)

if [[ ${#test_files[@]} -eq 0 ]]; then
    echo "no .bats files found"
    exit 0
fi

RESULTS_DIR="$(mktemp -d)"
trap 'rm -rf "$RESULTS_DIR"' EXIT
export BATS_BIN RESULTS_DIR

# The worker body is single quoted on purpose: it expands in the child shell.
# shellcheck disable=SC2016
for i in "${!test_files[@]}"; do
    printf '%s\0%s\0' "$i" "${test_files[$i]}"
done | xargs -0 -n 2 -P "$jobs" bash -c '
    "$BATS_BIN" "$2" >"$RESULTS_DIR/$1.out" 2>&1
    echo "$?" >"$RESULTS_DIR/$1.rc"
' _

failed=0
for i in "${!test_files[@]}"; do
    echo "# ${test_files[$i]}"
    cat "$RESULTS_DIR/$i.out"
    if [[ "$(cat "$RESULTS_DIR/$i.rc")" != "0" ]]; then
        failed=$((failed + 1))
    fi
done

if ((failed > 0)); then
    echo "$failed of ${#test_files[@]} bats files failed" >&2
    exit 1
fi
echo "all ${#test_files[@]} bats files passed (jobs: $jobs)"
