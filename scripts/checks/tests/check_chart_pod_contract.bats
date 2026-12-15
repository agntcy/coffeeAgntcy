#!/usr/bin/env bats
# End-to-end test for check_chart_pod_contract.bash: the script renders real
# charts with the real helm (the rendered output is what it judges), so the
# fixture holds tiny charts, good and bad, next to a copy of the script. The
# script resolves helm via $REPO_ROOT/.tools/bin first, then PATH.

load '../../lib/testing.sh'

SCRIPT_UNDER_TEST="$BATS_TEST_DIRNAME/../check_chart_pod_contract.bash"

setup() {
    if ! command -v helm >/dev/null 2>&1 && [[ ! -x "$BATS_TEST_DIRNAME/../../../.tools/bin/helm" ]]; then
        skip "helm is not installed (run scripts/setup.sh)"
    fi
    FIXTURE_REPO="$BATS_TEST_TMPDIR/repo"
    CHARTS="$FIXTURE_REPO/charts"
    mkdir -p "$FIXTURE_REPO/scripts/checks" "$FIXTURE_REPO/.tools/bin" "$CHARTS"
    cp "$SCRIPT_UNDER_TEST" "$FIXTURE_REPO/scripts/checks/check_chart_pod_contract.bash"
    chmod +x "$FIXTURE_REPO/scripts/checks/check_chart_pod_contract.bash"
    SCRIPT="$FIXTURE_REPO/scripts/checks/check_chart_pod_contract.bash"
    if [[ -x "$BATS_TEST_DIRNAME/../../../.tools/bin/helm" ]]; then
        ln -s "$BATS_TEST_DIRNAME/../../../.tools/bin/helm" "$FIXTURE_REPO/.tools/bin/helm"
    fi
}

# add_chart <name> <pod spec lines...>: a chart with one Deployment whose pod
# spec starts with the given lines (6 spaces of indent are added).
add_chart() {
    local name="$1"
    shift
    mkdir -p "$CHARTS/$name/templates"
    printf 'apiVersion: v2\nname: %s\nversion: 0.1.0\n' "$name" >"$CHARTS/$name/Chart.yaml"
    {
        printf 'apiVersion: apps/v1\nkind: Deployment\nmetadata:\n  name: %s\nspec:\n' "$name"
        printf '  selector:\n    matchLabels:\n      app: %s\n  template:\n    metadata:\n      labels:\n        app: %s\n    spec:\n' "$name" "$name"
        local line
        for line in "$@"; do printf '      %s\n' "$line"; done
        printf '      containers:\n      - name: main\n        image: busybox\n'
    } >"$CHARTS/$name/templates/deployment.yaml"
}

@test "passes when every Deployment turns service links off" {
    add_chart good "enableServiceLinks: false"
    add_chart also-good "enableServiceLinks: false"

    run "$SCRIPT" "$CHARTS"
    [ "$status" -eq 0 ]
    [[ "$output" == *"OK: 2 chart(s)"* ]]
}

@test "fails and names a chart whose Deployment leaves service links on" {
    add_chart good "enableServiceLinks: false"
    add_chart bad "serviceAccountName: x"

    run "$SCRIPT" "$CHARTS"
    [ "$status" -eq 1 ]
    [[ "$output" == *"FAIL: bad"* ]]
    [[ "$output" == *"enableServiceLinks"* ]]
    [[ "$output" != *"FAIL: good"* ]]
}

@test "fails when service links are explicitly turned on" {
    add_chart bad "enableServiceLinks: true"

    run "$SCRIPT" "$CHARTS"
    [ "$status" -eq 1 ]
    [[ "$output" == *"FAIL: bad"* ]]
}

@test "skips a chart that has no Deployment" {
    add_chart good "enableServiceLinks: false"
    mkdir -p "$CHARTS/config-only/templates"
    printf 'apiVersion: v2\nname: config-only\nversion: 0.1.0\n' >"$CHARTS/config-only/Chart.yaml"
    printf 'apiVersion: v1\nkind: ConfigMap\nmetadata:\n  name: c\n' >"$CHARTS/config-only/templates/cm.yaml"

    run "$SCRIPT" "$CHARTS"
    [ "$status" -eq 0 ]
    [[ "$output" == *"OK: 1 chart(s)"* ]]
}

@test "skips an umbrella chart that declares dependencies" {
    add_chart good "enableServiceLinks: false"
    mkdir -p "$CHARTS/umbrella"
    printf 'apiVersion: v2\nname: umbrella\nversion: 0.1.0\ndependencies:\n  - name: good\n    version: "0.1.0"\n    repository: "file://../good"\n' >"$CHARTS/umbrella/Chart.yaml"

    run "$SCRIPT" "$CHARTS"
    [ "$status" -eq 0 ]
    [[ "$output" == *"OK: 1 chart(s)"* ]]
}

@test "fails when it finds no chart to check" {
    run "$SCRIPT" "$CHARTS"
    [ "$status" -eq 1 ]
    [[ "$output" == *"no chart"* ]]
}

@test "rejects more than one argument" {
    run "$SCRIPT" a b
    [ "$status" -eq 2 ]
    [[ "$output" == *"Usage:"* ]]
}

# add_config_chart <name> <honor>: a chart with a `config:` values section
# and a ConfigMap that renders .Values.extraEnv when <honor> is yes.
add_config_chart() {
    local name="$1" honor="$2"
    add_chart "$name" "enableServiceLinks: false"
    printf 'config:\n  key: v\n' >"$CHARTS/$name/values.yaml"
    {
        printf 'apiVersion: v1\nkind: ConfigMap\nmetadata:\n  name: %s-configmap\ndata:\n  KEY: "{{ .Values.config.key }}"\n' "$name"
        if [[ "$honor" == yes ]]; then
            printf '{{- range $k, $v := .Values.extraEnv }}\n  {{ $k }}: {{ $v | quote }}\n{{- end }}\n'
        fi
    } >"$CHARTS/$name/templates/configmap.yaml"
}

@test "passes when a chart with a config section renders extraEnv into its ConfigMap" {
    add_config_chart honors yes

    run "$SCRIPT" "$CHARTS"
    [ "$status" -eq 0 ]
    [[ "$output" == *"extraEnv"* ]]
}

@test "fails and names a chart with a config section that ignores extraEnv" {
    add_config_chart honors yes
    add_config_chart ignores no

    run "$SCRIPT" "$CHARTS"
    [ "$status" -eq 1 ]
    [[ "$output" == *"FAIL: ignores: extraEnv"* ]]
    [[ "$output" != *"FAIL: honors"* ]]
}

@test "does not ask for extraEnv from a chart without a config section" {
    add_chart plain "enableServiceLinks: false"

    run "$SCRIPT" "$CHARTS"
    [ "$status" -eq 0 ]
}
