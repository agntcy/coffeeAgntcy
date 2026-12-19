#!/usr/bin/env bats
# Every service chart whose ConfigMap carries the Azure address
# (AZURE_API_BASE) also carries the model proxy address, set from
# config.litellmProxyBaseUrl, next to it. Renders the real charts with the
# real helm.

HELM_DIR="$BATS_TEST_DIRNAME/../../../coffeeAGNTCY/coffee_agents/lungo/deployment/helm"

setup() {
    if [[ -x "$BATS_TEST_DIRNAME/../../../.tools/bin/helm" ]]; then
        HELM="$BATS_TEST_DIRNAME/../../../.tools/bin/helm"
    elif command -v helm >/dev/null 2>&1; then
        HELM="$(command -v helm)"
    else
        skip "helm is not installed (run scripts/setup.sh)"
    fi
}

azure_charts() {
    grep -l 'AZURE_API_BASE' "$HELM_DIR"/*/templates/configmap.tpl.yaml | while read -r file; do
        basename "$(dirname "$(dirname "$file")")"
    done
}

@test "the charts with an Azure address are found" {
    run azure_charts
    [ "$status" -eq 0 ]
    [ "$(wc -l <<<"$output")" -ge 10 ]
}

@test "each of them renders the model proxy address from config.litellmProxyBaseUrl" {
    local chart
    for chart in $(azure_charts); do
        run "$HELM" template check "$HELM_DIR/$chart" --set config.litellmProxyBaseUrl=http://proxy:4000
        [ "$status" -eq 0 ] || { echo "$chart: $output"; return 1; }
        [[ "$output" == *'LITELLM_PROXY_BASE_URL: "http://proxy:4000"'* ]] || { echo "$chart: no proxy address"; return 1; }
    done
}

@test "each of them leaves the model proxy address empty by default" {
    local chart
    for chart in $(azure_charts); do
        run "$HELM" template check "$HELM_DIR/$chart"
        [ "$status" -eq 0 ] || { echo "$chart: $output"; return 1; }
        [[ "$output" == *'LITELLM_PROXY_BASE_URL: ""'* ]] || { echo "$chart: not empty by default"; return 1; }
    done
}
