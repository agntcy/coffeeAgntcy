#!/usr/bin/env bash
# Checks what the service charts promise about the pods they render, by
# rendering every chart with `helm template` (default values) and judging
# the result:
#
#   1. Every Deployment sets `enableServiceLinks: false` in its pod spec.
#      Kubernetes otherwise injects <SERVICE>_PORT and <SERVICE>_SERVICE_*
#      variables for every Service of the namespace into every pod. A
#      Service named `recruiter` injects RECRUITER_PORT=tcp://<ip>:8881,
#      which the recruiter application also reads as its own port, so the
#      pod crashes at start (found by a kind cluster install; the
#      published image that predates the read is why a running deployment
#      does not show it). No chart reads a service link variable.
#   2. A chart whose values.yaml has a `config:` section renders each entry
#      of `.Values.extraEnv` as one more key of its ConfigMap, so a test
#      environment can set an environment variable without editing the
#      chart (checked by rendering with --set extraEnv.<key>=<value>).
#
# A chart that declares `dependencies:` is an umbrella (its subcharts are
# rendered on their own) and a chart without a Deployment has nothing to
# check; both are skipped. Fails when no chart is checked at all, so a
# moved directory cannot turn the check into a no-op.
#
# Resolves helm via .tools/bin first, falling back to PATH (see setup.sh).
#
# Usage: scripts/checks/check_chart_pod_contract.bash [charts-dir]
#   charts-dir  directory whose subdirectories are charts (default:
#               coffeeAGNTCY/coffee_agents/lungo/deployment/helm)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

if [[ $# -gt 1 ]]; then
    echo "Usage: $0 [charts-dir]" >&2
    exit 2
fi
CHARTS_DIR="${1:-$REPO_ROOT/coffeeAGNTCY/coffee_agents/lungo/deployment/helm}"

if [[ -x "$REPO_ROOT/.tools/bin/helm" ]]; then
    HELM="$REPO_ROOT/.tools/bin/helm"
elif command -v helm >/dev/null 2>&1; then
    HELM="$(command -v helm)"
else
    echo "error: helm not found - run ./scripts/setup.sh (or 'task setup') first." >&2
    exit 2
fi

# Prints the name of each Deployment of a rendered chart whose pod spec does
# not turn service links off.
deployments_with_service_links() {
    awk '
        function flush() {
            if (is_deployment && !links_off) print name
            is_deployment = 0; links_off = 0; name = ""; in_metadata = 0
        }
        /^---/ { flush(); next }
        /^kind: Deployment$/ { is_deployment = 1 }
        /^metadata:/ { in_metadata = 1; next }
        in_metadata && /^  name:/ { name = $2; in_metadata = 0 }
        /^      enableServiceLinks: false$/ { links_off = 1 }
        END { flush() }
    '
}

checked=0
extra_checked=0
failed=0
for chart in "$CHARTS_DIR"/*/; do
    chart="${chart%/}"
    [[ -f "$chart/Chart.yaml" ]] || continue
    if grep -q '^dependencies:' "$chart/Chart.yaml"; then
        continue
    fi
    if ! rendered="$("$HELM" template check "$chart" 2>&1)"; then
        echo "FAIL: $(basename "$chart"): helm template failed:"
        echo "$rendered"
        failed=1
        checked=$((checked + 1))
        continue
    fi
    if ! grep -q '^kind: Deployment$' <<<"$rendered"; then
        continue
    fi
    checked=$((checked + 1))
    if grep -q '^config:' "$chart/values.yaml" 2>/dev/null; then
        with_extra="$("$HELM" template check "$chart" --set "extraEnv.CONTRACT_TEST_KEY=contract-test-value" 2>&1)"
        if ! grep -q '^  CONTRACT_TEST_KEY: "contract-test-value"$' <<<"$with_extra"; then
            echo "FAIL: $(basename "$chart"): extraEnv entries are not rendered into the ConfigMap"
            failed=1
        fi
        extra_checked=$((extra_checked + 1))
    fi
    while IFS= read -r deployment; do
        [[ -n "$deployment" ]] || continue
        echo "FAIL: $(basename "$chart"): Deployment $deployment does not set enableServiceLinks: false in its pod spec"
        failed=1
    done < <(deployments_with_service_links <<<"$rendered")
done

if [[ "$checked" -eq 0 ]]; then
    echo "FAIL: no chart with a Deployment found under $CHARTS_DIR"
    exit 1
fi
if [[ "$failed" -ne 0 ]]; then
    exit 1
fi
echo "OK: $checked chart(s) turn service links off, $extra_checked render extraEnv"
