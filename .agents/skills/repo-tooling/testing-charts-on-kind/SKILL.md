---
name: testing-charts-on-kind
description: >-
  Creates and removes the local kind cluster that the Helm chart tests of the
  lungo services run on (task kind:up, kind:build, kind:load, kind:proxy,
  kind:weather, kind:directory, kind:install, kind:wait, kind:smoke, kind:observability, kind:test, kind:down, kind:env, kind:list, kind:clean). Use when a chart test needs a real cluster, when a cluster of
  an earlier run is left behind, or when listing or cleaning what this clone
  created on the docker daemon.
---

# Testing charts on kind

## What this skill does

Wraps [scripts/kind/cluster.bash](../../../../scripts/kind/cluster.bash) (a
cluster of one *role*: `auction`, `full`, `lungo`, `logistics`,
`observability`, `recruiter` or `supply-chain`). The kind, kubectl and
helmfile it needs come from `./scripts/setup.sh` (full setup, not
`--lint-only`), pinned in `scripts/lib/versions.sh`.

Everything the scripts create outside the clone is named from the clone
namespace ([scripts/lib/clone_namespace.sh](../../../../scripts/lib/clone_namespace.sh):
`CLONE_NAMESPACE`, else the directory name of a tracked clone, else the
branch with a hash), so two clones run side by side:

| Resource | Name |
|---|---|
| kind cluster | `<namespace>-<role>` |
| docker network | `<namespace>-<role>`, labelled `io.agntcy.coffeeagntcy.clone=<namespace>` |
| containers on that network | `<namespace>-<role>-<name>`, same label |
| images | `ghcr.io/agntcy/coffee-agntcy/<image>:kind-<namespace>`, labelled with the namespace |
| kubeconfig | `.tools/kind/<namespace>-<role>.kubeconfig` in the clone (never `~/.kube/config`) |

The namespace part is cut to 20 characters with a hash when longer.

## Workflow

```
- [ ] 1. task kind:up -- --role auction     (about 35 s; refuses a name that exists, rolls back a failed start)
- [ ] 2. eval "$(task kind:env -- --role auction | sed 's/^/export /')"   (KUBECONFIG, KIND_CLUSTER_NAME, KIND_NETWORK)
- [ ] 3. task kind:build -- --role auction  (the images of the role, tagged kind-<namespace>; minutes, cached after the first run)
- [ ] 4. task kind:load -- --role auction   (docker save | ctr import into every node)
- [ ] 5. task kind:proxy -- --role auction  (fake model container <cluster>-proxy on the cluster network, prints the settings)
- [ ] 5a. roles with the weather service: task kind:weather -- --role auction (Open-Meteo stub container; install points the weather chart at it)
- [ ] 5b. recruiter role only: task kind:directory -- --role recruiter (postgres, zot and the directory API server, then the OASF records; needs dirctl and jq on the PATH)
- [ ] 6. task kind:install -- --role auction (helmfile sync of the local-cluster chart, only the parts of the role)
- [ ] 7. task kind:wait -- --role auction   (names the workloads that are not ready)
- [ ] 8. task kind:smoke -- --role auction  (port-forwards the supervisor, asks it its first suggested prompt, needs 200 and a response)
- [ ] 8a. roles with ClickHouse and Grafana: task kind:observability -- --role observability (spans in otel_traces, healthy datasource, provisioned dashboard)
- [ ] 9. UI tests on the cluster: task test:ui -- lungo --cluster auction (needs the cluster up and installed, e.g. left by task kind:test -- --role auction --keep; scripts/kind/serve.bash forwards the services and writes the ready file)
- [ ] 9a. or work with kubectl against that cluster
- [ ] 10. task kind:down -- --role auction   (cluster, labelled containers, network, kubeconfig, generated values and helmfile)
- [ ] 11. task kind:list shows what of this namespace is left; the user runs task kind:clean to remove it all
```

## One command

`task kind:test -- --role auction` runs steps 1 to 8a and then step 10, also
after a failure; `--keep` leaves the cluster up, `--skip-build` reuses the
images and `--remove-images` removes the host copies once they are loaded (the
disk of the Docker VM holds only a few roles at once). CI runs this per role.

## Notes

- `kind:install` generates `.tools/kind/<cluster>.values.yaml` and a copy of the
  helmfile with absolute paths there, so the chart stays untouched. The roles
  and their images and parts live in
  [scripts/kind/groups.sh](../../../../scripts/kind/groups.sh). Azure settings
  of the caller are removed from the environment of helmfile on purpose.
- The proxy is `astral/uv` (pinned in `scripts/lib/uv-image.txt`) running
  `llm_testkit.proxy_cli` on the recordings of `lungo/tests/recordings`, both
  mounted read-only.

- `down` removes only resources whose name and label agree with this clone, and
  leaves (with an error) a network or container of the same name that carries
  another label.
- `kind:clean` also removes the images (they outlive `kind:down` so that the next role reuses them); it asks for confirmation and exits 2 without a terminal; only the
  user passes `--yes`. `--namespace N` cleans another namespace on purpose.
- `kind:install` on a cluster that is up does not restart pods whose configmap
  changed (helm does not): restart the deployments with `kubectl rollout
  restart`, or take a new cluster.
- Images are loaded into the nodes without a registry: a registry on the host
  cannot be reached by the daemon of Docker Desktop, which does the pushing.
