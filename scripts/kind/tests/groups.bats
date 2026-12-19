#!/usr/bin/env bats
# Unit tests for scripts/kind/groups.sh: which images and which umbrella
# releases a role of the kind cluster tests installs.

load '../groups.sh'

CHARTS="$BATS_TEST_DIRNAME/../../../coffeeAGNTCY/coffee_agents/lungo/deployment/helm"

@test "the auction role has its supervisor, three farms and two MCP servers, and no UI image" {
    run kind_role_images auction
    [ "$status" -eq 0 ]
    [[ "$output" == *"auction-supervisor"* ]]
    [[ "$output" == *"brazil-farm"* && "$output" == *"colombia-farm"* && "$output" == *"vietnam-farm"* ]]
    [[ "$output" == *"weather-mcp-server"* && "$output" == *"payment-mcp-server"* ]]
    [[ "$output" != *"lungo-ui"* ]]
}

@test "the observability role installs what the auction role installs" {
    [ "$(kind_role_images observability)" = "$(kind_role_images auction)" ]
}

@test "the recruiter role has the recruiter, its supervisor and the farms it recruits" {
    run kind_role_images recruiter
    [[ "$output" == *"recruiter-supervisor"* ]]
    [[ "$output" == *"recruiter "* || "$output" == *"recruiter"$'\n'* ]]
    [[ "$output" == *"brazil-farm"* ]]
}

@test "the full role has every image, the UI included" {
    run kind_role_images full
    [ "$(wc -w <<<"$output")" -eq 18 ]
    [[ "$output" == *"lungo-ui"* ]]
}

@test "the lungo role is the full role" {
    [ "$(kind_role_images lungo)" = "$(kind_role_images full)" ]
}

@test "a release key exists for every image and names a dependency of the umbrella" {
    local image key
    for image in $(kind_role_images full); do
        for key in $(kind_image_releases "$image"); do
            grep -q "condition: $key.enabled" "$CHARTS/local-cluster/Chart.yaml" || { echo "$image: no dependency $key"; return 1; }
        done
    done
}

@test "the three suppliers are three releases of one image" {
    run kind_image_releases supply-chain-supplier
    [ "$output" = "supply-chain-supplier-a supply-chain-supplier-b supply-chain-supplier-c" ]
}

@test "every umbrella dependency of a service is owned by one image" {
    local key owned
    owned=" $(for image in $(kind_role_images full); do kind_image_releases "$image"; done | tr '\n' ' ') "
    while read -r key; do
        case "$key" in slim | nats | clickhouse | opentelemetry-collector | grafana) continue ;; esac
        [[ "$owned" == *" $key "* ]] || { echo "no image owns $key"; return 1; }
    done < <(sed -n 's/^    condition: \(.*\)\.enabled$/\1/p' "$CHARTS/local-cluster/Chart.yaml")
}

@test "an unknown role has no images" {
    run kind_role_images nonsense
    [ "$status" -eq 1 ]
}

@test "the transports and the collector are the infrastructure of every service role" {
    for role in auction logistics recruiter supply-chain; do
        [ "$(kind_role_infra "$role")" = "slim nats opentelemetry-collector" ]
    done
}

@test "observability and full add the telemetry stack" {
    for role in observability full lungo; do
        [[ "$(kind_role_infra "$role")" == "slim nats opentelemetry-collector clickhouse grafana" ]]
    done
}

@test "an unknown role has no infrastructure" {
    run kind_role_infra nonsense
    [ "$status" -eq 1 ]
}

@test "every role has a smoke target of a supervisor that has suggested prompts" {
    for role in auction logistics observability recruiter supply-chain full lungo; do
        read -r service port dir <<<"$(kind_role_smoke "$role")"
        [ -n "$service" ]
        [[ "$port" =~ ^[0-9]+$ ]]
        [ -f "$BATS_TEST_DIRNAME/../../../coffeeAGNTCY/coffee_agents/lungo/agents/supervisors/$dir/suggested_prompts.json" ]
    done
}

@test "an unknown role has no smoke target" {
    run kind_role_smoke nonsense
    [ "$status" -eq 1 ]
}
