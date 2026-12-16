#!/usr/bin/env bats
# An empty Identity address or key is no setting: the charts render
# IDENTITY_API_SERVER_URL and IDENTITY_API_KEY only when they have a value, so
# the services keep their own defaults (an empty variable would replace them
# and every identity check would fail with 401 "no API Key").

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

identity_charts() {
    grep -l 'IDENTITY_API' "$HELM_DIR"/*/templates/configmap.tpl.yaml | while read -r file; do
        basename "$(dirname "$(dirname "$file")")"
    done
}

@test "the charts with an Identity address are found" {
    run identity_charts
    [ "$status" -eq 0 ]
    [ "$(wc -l <<<"$output")" -ge 4 ]
}

@test "by default no chart renders IDENTITY_API_SERVER_URL or IDENTITY_API_KEY" {
    local chart
    for chart in $(identity_charts); do
        run "$HELM" template check "$HELM_DIR/$chart"
        [ "$status" -eq 0 ] || { echo "$chart: $output"; return 1; }
        [[ "$output" != *"IDENTITY_API_SERVER_URL"* && "$output" != *"IDENTITY_API_KEY"* ]] || { echo "$chart renders an empty identity setting"; return 1; }
    done
}

@test "a value is rendered as the variable" {
    local chart
    for chart in $(identity_charts); do
        run "$HELM" template check "$HELM_DIR/$chart" --set config.identityApiServerUrl=http://identity:1 --set config.identityApiKey=k1
        [ "$status" -eq 0 ] || { echo "$chart: $output"; return 1; }
        [[ "$output" == *'IDENTITY_API_SERVER_URL: "http://identity:1"'* ]] || { echo "$chart: no address"; return 1; }
        if grep -q 'IDENTITY_API_KEY' "$HELM_DIR/$chart/templates/configmap.tpl.yaml"; then
            [[ "$output" == *'IDENTITY_API_KEY: "k1"'* ]] || { echo "$chart: no key"; return 1; }
        fi
    done
}
