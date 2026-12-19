---
name: checking-version-sync
description: >-
  Runs task versions:check to confirm every versions.sh pin is the only
  copy of that tool. Use when changing a pin, a Node or uv install,
  docker/Dockerfile.ui, docker/Dockerfile.python-agent, a compose build
  or dir-mcp or dir-apiserver image line, an apiserver.env, a frontend
  engines field, or a doc that states
  the Node version or names a dir-mcp image tag. The apiserver.env files
  are generated from an overlay: edit apiserver.overrides.env.
---

# Checking version sync

## What this skill does

Runs `task versions:check` (defined in
[Taskfile.yaml](../../../../Taskfile.yaml), wrapping
[scripts/checks/check_versions.bash](../../../../scripts/checks/check_versions.bash))
to confirm every pin in
[scripts/lib/versions.sh](../../../../scripts/lib/versions.sh) is the only
copy of that tool. This is the same check `task check:all` runs as part
of [checks.yaml](../../../../.github/workflows/checks.yaml). The map of
every pin is [docs/tool-versions.md](../../../../docs/tool-versions.md),
and the Node procedure is
[docs/node-version.md](../../../../docs/node-version.md). See
[.agents/rules/quality/version-sync.md](../../../rules/quality/version-sync.md)
for the underlying rule.

## Workflow

```
- [ ] 1. Run: task versions:check
- [ ] 2. For a hardcoded node-version or FROM node tag, delete the
        literal and read NODE_VERSION (source scripts/lib/versions.sh in
        a workflow, or ${NODE_VERSION} in a Dockerfile). For a compose
        build or workflow build-args block that "passes NODE_VERSION",
        "passes UV_VERSION" or "passes DIR_MCP_VERSION as a build arg",
        delete that line: the Dockerfile ARG default is the version. For
        a doc that "names a versioned dir-mcp image tag", reword it to
        "the pinned dir-mcp image" with no version.
- [ ] 3. For an ARG default, marker line, image digest, digest record,
        compose image line, engines.node floor, or doc sentence that
        "differs from what task versions:sync would write", run:
        task versions:sync
        Review the new digest against
        docker buildx imagetools inspect node:<NODE_VERSION>-alpine
        (or ghcr.io/agntcy/dir-mcp:<DIR_MCP_VERSION> for dir-mcp)
- [ ] 4. For a numeric uv tag, a Helm version literal, a lockfile
        openspec or renovate version, or an OpenSpec generatedBy stamp
        that disagrees, read the pin. For a stale generatedBy stamp,
        run: task tools:sync-openspec. For a tool install the check
        reports "outside scripts/setup.sh" or an action that installs
        actionlint, bats, shellcheck, shfmt, or task, replace the action
        or install line with a task command (scripts/setup.sh installs
        the tool at its pin). For a setup-uv step that reports
        "without passing UV_VERSION", read UV_VERSION from
        scripts/lib/versions.sh into a step output and pass
        version: ${{ steps.<id>.outputs.UV_VERSION }}. For a uv digest
        or ARG default, a dir-mcp or dir-ctl digest, a compose image line or an
        apiserver.env, run:
        task versions:sync
- [ ] 5. Re-run task versions:check to confirm it's clean
```

## Notes

- Image builds need no setup. `scripts/env.sh` only puts `.tools/*` on
  `PATH` and exports no pin.
- `task versions:check` runs `scripts/tools/sync_versions.bash --check`
  for every derived copy. It compares against what a sync would write,
  needs no network, and never changes a file.
- `task versions:sync` does not talk to the registry when each digest
  record already names its current pin and the consumers already agree.
