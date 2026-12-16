---
name: testing-charts-on-kind
description: >-
  Creates and removes the local kind cluster that the Helm chart tests of the
  lungo services run on (task kind:up, kind:down, kind:env, kind:list,
  kind:clean). Use when a chart test needs a real cluster, when a cluster of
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
| kubeconfig | `.tools/kind/<namespace>-<role>.kubeconfig` in the clone (never `~/.kube/config`) |

The namespace part is cut to 20 characters with a hash when longer.

## Workflow

```
- [ ] 1. task kind:up -- --role auction     (about 35 s; refuses a name that exists, rolls back a failed start)
- [ ] 2. eval "$(task kind:env -- --role auction | sed 's/^/export /')"   (KUBECONFIG, KIND_CLUSTER_NAME, KIND_NETWORK)
- [ ] 3. work with kubectl against that cluster
- [ ] 4. task kind:down -- --role auction   (cluster, labelled containers, network, kubeconfig)
- [ ] 5. task kind:list shows what of this namespace is left; the user runs task kind:clean to remove it all
```

## Notes

- `down` removes only resources whose name and label agree with this clone, and
  leaves (with an error) a network or container of the same name that carries
  another label.
- `kind:clean` asks for confirmation and exits 2 without a terminal; only the
  user passes `--yes`. `--namespace N` cleans another namespace on purpose.
- Images are loaded into the nodes without a registry: a registry on the host
  cannot be reached by the daemon of Docker Desktop, which does the pushing.
