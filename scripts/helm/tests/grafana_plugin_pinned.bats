#!/usr/bin/env bats
# The Grafana of the local cluster installs its ClickHouse plugin at a pinned
# version: unpinned, every start downloads whatever the latest plugin is.

VALUES="$BATS_TEST_DIRNAME/../../../coffeeAGNTCY/coffee_agents/lungo/deployment/helm/local-cluster/grafana-values.yaml"

@test "every plugin Grafana installs has a version" {
    plugins="$(sed -n 's/^ *GF_PLUGINS_PREINSTALL_SYNC: "\(.*\)"$/\1/p' "$VALUES")"
    [ -n "$plugins" ]
    for plugin in ${plugins//,/ }; do
        [[ "$plugin" =~ ^[a-z0-9-]+@[0-9]+\.[0-9]+\.[0-9]+$ ]]
    done
}

@test "the deprecated unpinned setting is not used" {
    ! grep -q "GF_INSTALL_PLUGINS" "$VALUES"
}
