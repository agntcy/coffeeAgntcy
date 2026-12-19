---
name: helm-chart-pod-contract
description: >-
  Every Deployment that a service Helm chart in this repo renders turns
  Kubernetes service links off (`enableServiceLinks: false` in the pod
  spec), and every chart with a `config:` section renders `extraEnv`
  into its ConfigMap. Apply whenever editing a chart's templates. Checked by `task
  helm:check-pod-contract` (scripts/checks/check_chart_pod_contract.bash),
  which also runs as part of `task check:all` in
  .github/workflows/checks.yaml.
---

# Helm chart pod contract

## Rule

Every Deployment rendered by a chart under
`coffeeAGNTCY/coffee_agents/lungo/deployment/helm/` (the umbrella chart,
which only pulls in others, is skipped) sets `enableServiceLinks: false`
in its pod spec. The service charts pass their configuration explicitly,
through a ConfigMap and a Secret, and need nothing from service links.

Every chart whose `values.yaml` has a `config:` section also renders each
entry of `.Values.extraEnv` (default `{}`) as one more key of its
ConfigMap, so a test environment can set an environment variable without
editing the chart.

## Why

With service links on, Kubernetes injects `<SERVICE>_PORT` and
`<SERVICE>_SERVICE_*` variables for every Service of the namespace into
every pod. A Service named `recruiter` injects
`RECRUITER_PORT=tcp://<ip>:8881`, which the recruiter application also
reads as its own port, so the pod crashes at start with
`invalid literal for int()`. A kind cluster install found this. A
running deployment is unaffected only while it pins an image that
predates that read, so the next release would have broken it.

## How to apply

- Add `enableServiceLinks: false` under `spec:` of the pod template in the
  chart's `templates/deployment.tpl.yaml`, render `extraEnv` in its
  `templates/configmap.tpl.yaml`, then bump the chart version
  (see [helm-chart-version-bump](helm-chart-version-bump.md)).
- To check the whole repo: `task helm:check-pod-contract` (wraps
  [scripts/checks/check_chart_pod_contract.bash](../../../scripts/checks/check_chart_pod_contract.bash)).
  It needs the repo-local helm from `./scripts/setup.sh`.
- See the `checking-helm-chart-pod-contract` skill for the workflow.
