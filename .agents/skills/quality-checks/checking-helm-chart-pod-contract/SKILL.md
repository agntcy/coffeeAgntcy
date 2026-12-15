---
name: checking-helm-chart-pod-contract
description: >-
  Runs task helm:check-pod-contract to confirm every Deployment the service
  Helm charts render sets enableServiceLinks to false and that charts with a
  config section render extraEnv into their ConfigMap. Use after adding or
  editing a chart's deployment template, or before finishing any change
  inside a Helm chart directory.
---

# Checking the Helm chart pod contract

## What this skill does

Runs `task helm:check-pod-contract` (defined in
[Taskfile.yaml](../../../../Taskfile.yaml), wrapping
[scripts/checks/check_chart_pod_contract.bash](../../../../scripts/checks/check_chart_pod_contract.bash))
to render every chart with `helm template` and fail for each Deployment
that does not set `enableServiceLinks: false`. It is the same check `task
check:all` runs as part of
[checks.yaml](../../../../.github/workflows/checks.yaml). See
[.agents/rules/quality/helm-chart-pod-contract.md](../../../rules/quality/helm-chart-pod-contract.md)
for the underlying rule and the reason.

## Workflow

```
- [ ] 1. Run: task helm:check-pod-contract
- [ ] 2. For each flagged chart, add `enableServiceLinks: false` under
        `spec:` of the pod template in templates/deployment.tpl.yaml
- [ ] 3. For a chart that ignores extraEnv, append
        `{{- range $key, $value := .Values.extraEnv }}` rendering each as
        `  <key>: <value | quote>` to its configmap template and add
        `extraEnv: {}` to its values.yaml
- [ ] 4. Bump the chart version and the umbrella's pin, then run
        task helm:update-locks and task helm:check-versions
- [ ] 5. Re-run task helm:check-pod-contract to confirm it is clean
```

## Notes

- The check renders with default values and never changes a file.
- helm is the repo-local pinned binary from `./scripts/setup.sh`
  (`.tools/bin/helm`); run `source scripts/env.sh` or `task setup` first if
  it reports helm not found.
