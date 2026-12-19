#!/usr/bin/env bash
# The parts of the lungo cluster that each role of the kind cluster tests
# installs: the images to build and load, and the releases of the
# local-cluster umbrella chart that belong to an image. Source this file.
#
# The UI image only belongs to the full role: the UI tests run the dev server
# of the frontend on the host against the services of the cluster.

# The three images of the farms and the MCP server pair that the colombia farm
# calls are shared by the roles below.
_KIND_FARMS="brazil-farm colombia-farm vietnam-farm weather-mcp-server payment-mcp-server"

# kind_role_images <role>: the images of the role, space separated.
kind_role_images() {
    case "$1" in
        auction | observability) echo "auction-supervisor agentic-workflows-api $_KIND_FARMS" ;;
        logistics) echo "logistics-supervisor logistics-farm logistics-accountant logistics-shipper logistics-helpdesk agentic-workflows-api" ;;
        supply-chain) echo "supply-chain-buyer supply-chain-supplier supply-chain-logistics agentic-workflows-api" ;;
        recruiter) echo "recruiter recruiter-supervisor agentic-workflows-api $_KIND_FARMS" ;;
        full | lungo)
            echo "lungo-ui auction-supervisor agentic-workflows-api $_KIND_FARMS logistics-supervisor logistics-farm logistics-accountant logistics-shipper logistics-helpdesk recruiter recruiter-supervisor supply-chain-buyer supply-chain-supplier supply-chain-logistics"
            ;;
        *) return 1 ;;
    esac
}

# kind_image_releases <image>: the dependency keys of the umbrella chart that
# run the image, space separated.
kind_image_releases() {
    case "$1" in
        supply-chain-supplier) echo "supply-chain-supplier-a supply-chain-supplier-b supply-chain-supplier-c" ;;
        *) echo "$1" ;;
    esac
}

# kind_role_infra <role>: the dependency keys of the umbrella chart that the
# role installs besides the services: the transports and the OpenTelemetry
# collector (a service without a collector to export to crashes at startup or
# stalls for tens of seconds on every span flush, found on the logistics
# role), and for observability and full also ClickHouse and Grafana.
kind_role_infra() {
    case "$1" in
        auction | logistics | recruiter | supply-chain) echo "slim nats opentelemetry-collector" ;;
        observability | full | lungo) echo "slim nats opentelemetry-collector clickhouse grafana" ;;
        *) return 1 ;;
    esac
}

# kind_role_smoke <role>: "<service> <port> <supervisor directory>" of the
# supervisor that the smoke test of the role asks one suggested prompt.
kind_role_smoke() {
    case "$1" in
        auction | observability | full | lungo) echo "auction-supervisor 8000 auction" ;;
        logistics) echo "logistics-supervisor 9090 logistics" ;;
        recruiter) echo "recruiter-supervisor 8882 recruiter" ;;
        supply-chain) echo "supply-chain-buyer 9095 supply_chain" ;;
        *) return 1 ;;
    esac
}
