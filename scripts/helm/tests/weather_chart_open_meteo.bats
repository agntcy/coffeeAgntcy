#!/usr/bin/env bats
# The weather MCP server chart can point the service at another Open-Meteo
# (the stub of the kind tests) with openMeteoBase, and renders nothing for it
# by default, so the service keeps its own default address.

CHART="$BATS_TEST_DIRNAME/../../../coffeeAGNTCY/coffee_agents/lungo/deployment/helm/weather-mcp-server"

setup() {
    if [[ -x "$BATS_TEST_DIRNAME/../../../.tools/bin/helm" ]]; then
        HELM="$BATS_TEST_DIRNAME/../../../.tools/bin/helm"
    elif command -v helm >/dev/null 2>&1; then
        HELM="$(command -v helm)"
    else
        skip "helm is not installed (run scripts/setup.sh)"
    fi
}

@test "openMeteoBase renders OPEN_METEO_BASE" {
    run "$HELM" template check "$CHART" --set openMeteoBase=http://stub:8080/v1/forecast
    [ "$status" -eq 0 ]
    [[ "$output" == *"name: OPEN_METEO_BASE"* ]]
    [[ "$output" == *'value: "http://stub:8080/v1/forecast"'* ]]
}

@test "by default OPEN_METEO_BASE is not rendered" {
    run "$HELM" template check "$CHART"
    [ "$status" -eq 0 ]
    [[ "$output" != *"OPEN_METEO_BASE"* ]]
}
