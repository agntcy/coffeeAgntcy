#!/usr/bin/env bats
# Renders the real local secret template of the local-cluster umbrella chart
# with the real helm. The umbrella itself declares third-party dependencies
# that need the network, so the fixture chart holds only a copy of its
# values.yaml and templates/.

UMBRELLA="$BATS_TEST_DIRNAME/../../../coffeeAGNTCY/coffee_agents/lungo/deployment/helm/local-cluster"

setup() {
    if [[ -x "$BATS_TEST_DIRNAME/../../../.tools/bin/helm" ]]; then
        HELM="$BATS_TEST_DIRNAME/../../../.tools/bin/helm"
    elif command -v helm >/dev/null 2>&1; then
        HELM="$(command -v helm)"
    else
        skip "helm is not installed (run scripts/setup.sh)"
    fi
    CHART="$BATS_TEST_TMPDIR/chart"
    mkdir -p "$CHART"
    printf 'apiVersion: v2\nname: fixture\nversion: 0.1.0\n' >"$CHART/Chart.yaml"
    cp "$UMBRELLA/values.yaml" "$CHART/values.yaml"
    cp -R "$UMBRELLA/templates" "$CHART/templates"
}

render_secret() {
    "$HELM" template fixture "$CHART" --show-only templates/external-secret/local-secret.yaml "$@"
}

@test "the local secret keeps the model proxy key empty by default" {
    run render_secret
    [ "$status" -eq 0 ]
    [[ "$output" == *'LITELLM_PROXY_API_KEY: ""'* ]]
}

@test "the local secret carries the model proxy key when set" {
    run render_secret --set localExternalSecret.litellmProxyApiKey=k-1
    [ "$status" -eq 0 ]
    [[ "$output" == *'LITELLM_PROXY_API_KEY: "k-1"'* ]]
}

@test "the local secret does not carry the model proxy address, which is no secret" {
    run render_secret --set localExternalSecret.litellmProxyBaseUrl=http://proxy:4000
    [ "$status" -eq 0 ]
    [[ "$output" != *"LITELLM_PROXY_BASE_URL"* ]]
}

@test "the local secret still carries the Azure key and the SLIM secret" {
    run render_secret --set localExternalSecret.azureApiKey=az
    [ "$status" -eq 0 ]
    [[ "$output" == *'AZURE_API_KEY: "az"'* ]]
    [[ "$output" == *"SLIM_SHARED_SECRET:"* ]]
}
