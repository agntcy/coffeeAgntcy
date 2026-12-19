#!/usr/bin/env bats
# Tests of scripts/kind/weather_stub.bash against stubs of docker and kind.

load 'stubs.bash'

setup() {
    stubs_install
    FIXTURE_REPO="$BATS_TEST_TMPDIR/repo"
    HELPERS="$FIXTURE_REPO/coffeeAGNTCY/coffee_agents/lungo/tests/integration/helpers"
    mkdir -p "$FIXTURE_REPO/scripts/kind" "$FIXTURE_REPO/scripts/lib" "$HELPERS"
    echo "# stub" >"$HELPERS/open_meteo_stub.py"
    cp "$BATS_TEST_DIRNAME/../weather_stub.bash" "$BATS_TEST_DIRNAME/../lib.sh" "$FIXTURE_REPO/scripts/kind/"
    cp "$BATS_TEST_DIRNAME/../../lib/clone_namespace.sh" "$BATS_TEST_DIRNAME/../../lib/uv-image.txt" "$FIXTURE_REPO/scripts/lib/"
    SCRIPT="$FIXTURE_REPO/scripts/kind/weather_stub.bash"
    export CLONE_NAMESPACE=t1
    echo "t1" >"$STUB_STATE/networks/t1-auction"
}

@test "starts a labelled container named after the cluster on its network" {
    run "$SCRIPT" --role auction
    [ "$status" -eq 0 ]
    [ "$(cat "$STUB_STATE/containers/t1-auction-weather")" = "t1" ]
    grep -q "^docker run -d --name t1-auction-weather --network t1-auction --label=io.agntcy.coffeeagntcy.clone=t1 " "$STUB_STATE/calls.log"
}

@test "serves the stub of the host tests read-only on every interface with the pinned image" {
    run "$SCRIPT" --role auction
    line="$(grep '^docker run -d' "$STUB_STATE/calls.log")"
    [[ "$line" == *"$HELPERS/open_meteo_stub.py:/stub/open_meteo_stub.py:ro"* ]]
    read -r uv_version uv_digest < <(grep -v '^#' "$FIXTURE_REPO/scripts/lib/uv-image.txt" | tail -n1)
    [[ "$line" == *"astral/uv:${uv_version}-python3.13-trixie-slim@${uv_digest}"* ]]
    [[ "$line" == *"/stub/open_meteo_stub.py --host 0.0.0.0 --port 8080"* ]]
}

@test "prints the address for the weather chart" {
    run "$SCRIPT" --role auction
    [[ "$output" == *"OPEN_METEO_BASE=http://t1-auction-weather:8080/v1/forecast"* ]]
}

@test "refuses to adopt a container of that name" {
    echo "other" >"$STUB_STATE/containers/t1-auction-weather"
    run "$SCRIPT" --role auction
    [ "$status" -eq 1 ]
    [ "$(cat "$STUB_STATE/containers/t1-auction-weather")" = "other" ]
}

@test "a stub that does not start is removed and reported with its log" {
    touch "$STUB_STATE/fail-proxy"
    run "$SCRIPT" --role auction
    [ "$status" -eq 1 ]
    [ ! -e "$STUB_STATE/containers/t1-auction-weather" ]
}

@test "an unknown role is a usage error" {
    run "$SCRIPT" --role nonsense
    [ "$status" -eq 2 ]
}
