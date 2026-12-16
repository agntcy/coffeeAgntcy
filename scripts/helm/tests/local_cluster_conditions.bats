#!/usr/bin/env bats
# The local-cluster umbrella chart lets an install pick its parts: every
# dependency (by its alias when it has one) has a condition
# <name>.enabled, which a missing value leaves true. The kind cluster tests
# install one group of services with `<name>.enabled=false` for the rest.

CHART="$BATS_TEST_DIRNAME/../../../coffeeAGNTCY/coffee_agents/lungo/deployment/helm/local-cluster/Chart.yaml"

# Prints "<name-or-alias> <condition>" for each dependency of the chart,
# the condition empty when it has none.
dependencies() {
    awk '
        function flush() { if (key != "") print key, condition; key = ""; condition = "" }
        /^dependencies:/ { in_deps = 1; next }
        !in_deps { next }
        /^  - name:/ { flush(); key = $3 }
        /^    alias:/ { key = $2 }
        /^    condition:/ { condition = $2 }
        END { flush() }
    ' "$CHART"
}

@test "the chart declares dependencies" {
    run dependencies
    [ "$status" -eq 0 ]
    [ "$(wc -l <<<"$output")" -ge 20 ]
}

@test "every dependency has the condition <name>.enabled" {
    local key condition
    while read -r key condition; do
        [ "$condition" = "$key.enabled" ] || { echo "$key has condition '$condition'"; return 1; }
    done < <(dependencies)
}
