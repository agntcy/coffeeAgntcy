#!/usr/bin/env bash
# Installs the AGNTCY Directory into the kind cluster of a role and publishes
# the OASF records of the lungo agents to it, so that the recruiter finds the
# farms. The stack is the one of the docker-compose profile "recruiter" -
# postgres, zot and the directory API server, with the images and the
# configuration of docker-compose.yaml and config/docker/dir/ - applied as
# plain Deployments and Services (the upstream chart is not used: it brings
# authentication, routing and storage that the tests do not need). The records
# are pushed with push_oasf_records.sh through a port-forward, so dirctl and
# jq must be on the PATH, as for the recruiter tests on the host.
#
# Usage: directory.bash [--role R]
#   --role  the role of the cluster (default recruiter)
# Exit codes: 0 installed, 1 failed, 2 usage error or a missing tool.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=scripts/lib/clone_namespace.sh
source "$REPO_ROOT/scripts/lib/clone_namespace.sh"
# shellcheck source=scripts/kind/lib.sh
source "$SCRIPT_DIR/lib.sh"

LUNGO_DIR="$REPO_ROOT/coffeeAGNTCY/coffee_agents/lungo"

usage() {
    sed -n '2,/^set -uo/p' "${BASH_SOURCE[0]}" | sed '$d' | sed 's/^# \{0,1\}//' >&2
}

role="recruiter"
while [[ $# -gt 0 ]]; do
    case "$1" in
        --role)
            role="${2:-}"
            shift 2 || true
            ;;
        *)
            echo "error: unknown option '$1'" >&2
            usage
            exit 2
            ;;
    esac
done

kind_valid_role "$role" || {
    echo "error: unknown role '$role'" >&2
    usage
    exit 2
}

NAMESPACE="$(cd "$REPO_ROOT" && clone_namespace)" || exit 2
kind_names "$NAMESPACE" "$role"
KUBECONFIG_FILE="$REPO_ROOT/.tools/kind/$KIND_CLUSTER.kubeconfig"
if [[ ! -e "$KUBECONFIG_FILE" ]]; then
    echo "error: no kubeconfig for $KIND_CLUSTER; run cluster.bash up --role $role first" >&2
    exit 1
fi

export PATH="$REPO_ROOT/.tools/bin:$PATH"
for tool in kubectl dirctl jq; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "error: $tool not found on the PATH (dirctl: https://github.com/agntcy/dir/releases, needed to publish the records)" >&2
        exit 2
    fi
done
k() { kubectl --kubeconfig "$KUBECONFIG_FILE" "$@"; }

# The image of a service of docker-compose.yaml, with its digest.
compose_image() {
    awk -v svc="  $1:" '$0 == svc {found = 1; next} found && /^  [a-z]/ {exit} found && /^    image:/ {print $2; exit}' "$LUNGO_DIR/docker-compose.yaml"
}
apiserver_image="$(compose_image dir-api-server)"
postgres_image="$(compose_image postgres)"
zot_image="$(compose_image zot)"
for image in "$apiserver_image" "$postgres_image" "$zot_image"; do
    [[ -n "$image" ]] || {
        echo "error: an image of the directory stack is missing in docker-compose.yaml" >&2
        exit 1
    }
done

k create configmap dir-apiserver-env "--from-env-file=$LUNGO_DIR/config/docker/dir/apiserver.env" --dry-run=client -o yaml | k apply -f - || exit 1
k create configmap zot-config "--from-file=config.json=$LUNGO_DIR/config/docker/dir/zot-config.json" --dry-run=client -o yaml | k apply -f - || exit 1

k apply -f - <<MANIFEST || exit 1
apiVersion: apps/v1
kind: Deployment
metadata:
  name: postgres
spec:
  replicas: 1
  selector:
    matchLabels: {app: postgres}
  template:
    metadata:
      labels: {app: postgres}
    spec:
      enableServiceLinks: false
      containers:
        - name: postgres
          image: $postgres_image
          env:
            - {name: POSTGRES_USER, value: postgres}
            - {name: POSTGRES_PASSWORD, value: postgres}
            - {name: POSTGRES_DB, value: directory}
          ports:
            - containerPort: 5432
          readinessProbe:
            exec:
              command: ["pg_isready", "-U", "postgres", "-d", "directory"]
            periodSeconds: 5
---
apiVersion: v1
kind: Service
metadata:
  name: postgres
spec:
  selector: {app: postgres}
  ports:
    - port: 5432
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: zot
spec:
  replicas: 1
  selector:
    matchLabels: {app: zot}
  template:
    metadata:
      labels: {app: zot}
    spec:
      enableServiceLinks: false
      containers:
        - name: zot
          image: $zot_image
          ports:
            - containerPort: 5000
          volumeMounts:
            - {name: config, mountPath: /etc/zot/config.json, subPath: config.json, readOnly: true}
            - {name: storage, mountPath: /var/lib/registry}
      volumes:
        - name: config
          configMap: {name: zot-config}
        - name: storage
          emptyDir: {}
---
apiVersion: v1
kind: Service
metadata:
  name: zot
spec:
  selector: {app: zot}
  ports:
    - port: 5000
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: dir-api-server
spec:
  replicas: 1
  selector:
    matchLabels: {app: dir-api-server}
  template:
    metadata:
      labels: {app: dir-api-server}
    spec:
      enableServiceLinks: false
      containers:
        - name: dir-api-server
          image: $apiserver_image
          envFrom:
            - configMapRef: {name: dir-apiserver-env}
          ports:
            - containerPort: 8888
          readinessProbe:
            tcpSocket: {port: 8888}
            initialDelaySeconds: 5
            periodSeconds: 5
---
apiVersion: v1
kind: Service
metadata:
  name: dir-api-server
spec:
  selector: {app: dir-api-server}
  ports:
    - port: 8888
MANIFEST

for deployment in postgres zot dir-api-server; do
    if ! k rollout status "deployment/$deployment" --timeout=300s; then
        echo "error: deployment $deployment of the directory did not become ready" >&2
        exit 1
    fi
done

work="$(mktemp -d)"
forward_pid=""
cleanup() {
    [[ -n "$forward_pid" ]] && kill "$forward_pid" 2>/dev/null
    rm -rf "$work"
}
trap cleanup EXIT

k port-forward svc/dir-api-server :8888 >"$work/forward.log" 2>&1 &
forward_pid=$!
local_port=""
for _ in $(seq 1 30); do
    local_port="$(sed -n 's/^Forwarding from 127\.0\.0\.1:\([0-9]*\) ->.*/\1/p' "$work/forward.log" | head -n1)"
    [[ -n "$local_port" ]] && break
    sleep 1
done
if [[ -z "$local_port" ]]; then
    echo "error: port-forward to dir-api-server failed:" >&2
    cat "$work/forward.log" >&2
    exit 1
fi

if ! "$LUNGO_DIR/scripts/push_oasf_records.sh" --server-addr "127.0.0.1:$local_port"; then
    echo "error: push_oasf_records.sh failed" >&2
    exit 1
fi
echo "directory installed in $KIND_CLUSTER and the records are published"
