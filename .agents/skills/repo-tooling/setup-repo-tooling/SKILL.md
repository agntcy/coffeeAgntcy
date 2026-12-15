---
name: setup-repo-tooling
description: >-
  Bootstraps this repo's toolchain (task, actionlint, shellcheck, shfmt,
  bats, uv, helm, node, openspec, renovate, dir-mcp) into repo-local .tools/bin,
  .tools/bats/bin and .tools/node/bin directories and puts them on PATH
  for the session. Use before running any other task in this repo, or
  whenever `task`, `actionlint`, `shellcheck`, `shfmt`, `bats`, `uv`, `helm`,
  `node`, `npm`, `openspec`, `renovate`, or `dir-mcp` are reported as not found.
---

# Set up repo tooling

## When to use

Before doing anything else in this repo, or when a command fails with
`task: command not found` / `actionlint: command not found` / `shellcheck:
command not found` / `shfmt: command not found` / `bats: command not
found` / `uv: command not found` / `helm: command not found` / `node: command not found` / `npm:
command not found` / `openspec: command not found` / `renovate: command
not found` / `dir-mcp: command not found`.

This skill is the one deliberate exception to the script -> Taskfile task
-> skill hierarchy described in
[`.agents/rules/meta/repo-operation-pipeline.md`](../../../rules/meta/repo-operation-pipeline.md):
it calls `scripts/setup.sh` directly rather than through a `task` command,
because `task` itself doesn't exist yet on a fresh clone - bootstrapping it
*through* the Taskfile would be circular.

## What it does

`task tools:versions` prints the version of every pinned tool (read-only,
from `scripts/lib/versions.sh`); `scripts/setup.sh` installs them.

`scripts/setup.sh` installs `task`, `actionlint`, `shellcheck`, `shfmt`,
`bats`, `uv`, `helm`, `node`, `openspec`, `renovate`, and `dir-mcp` into `.tools/` - inside this repo only, never the
user's global PATH, shell profile, or home directory - and is safe to
re-run any time (it's a no-op if everything is already present at its
pinned version, per
[`.agents/rules/meta/pinned-tool-versions.md`](../../../rules/meta/pinned-tool-versions.md)).
Every archive or binary it downloads is verified against the SHA-256 pinned in
[`scripts/lib/checksums.txt`](../../../../scripts/lib/checksums.txt) before
it is unpacked; a mismatch or a missing pin aborts the install (refresh the
pins with `task tools:checksums` - see the `manage-repo-tooling` skill).
If neither `curl` nor `wget` is present, it installs `curl` itself via
whatever OS package manager is already on the machine (or prints manual
instructions if it can't).

`openspec` (`@fission-ai/openspec`) and `renovate` ship as npm packages
rather than standalone binaries, so `setup.sh` bootstraps its own pinned
Node.js first and installs both with that Node's `npm ci --ignore-scripts`
from the committed lockfile in
[`scripts/lib/npm-tools/`](../../../../scripts/lib/npm-tools/package-lock.json)
(its `package.json` is generated from the versions.sh pins)
(into `.tools/npm/`, symlinked from `.tools/bin/`). Node lands in
`.tools/node/` rather than the flat `.tools/bin/`, because its `npm`/`npx`
are symlinks resolved relative to a sibling `lib/node_modules/npm/` and
can't be moved independently of that directory the way every other tool's
single relocatable binary can - `scripts/env.sh` puts both `.tools/bin`
and `.tools/node/bin` on PATH to cover it. It exports no pin: a local UI
or Python agent image build reads its version from the Dockerfile
default, which `task versions:sync` generates.
`bats` likewise ships as a
`bin/` + `libexec/` + `lib/` tree, so it lands in `.tools/bats/`, whose
`bin/` `scripts/env.sh` also puts on PATH.

`dir-mcp` (the Directory MCP server the recruiter agent launches, found with
`shutil.which("dir-mcp")`) is a single raw binary installed into
`.tools/bin/dir-mcp` by the full setup only; `--lint-only` skips it
(`dir-mcp: skipped (--lint-only)`). It has no `--version`, so setup records
the installed version in `.tools/stamps/dir-mcp` and reinstalls when that
stamp is missing or differs from the pin.

`kind`, `kubectl` and `helmfile` (the tools of the kind cluster tests of the
Helm charts) follow the same rules: raw binaries (`helmfile` in a tar.gz)
installed into `.tools/bin/` by the full setup only, stamped in
`.tools/stamps/<tool>`, skipped by `--lint-only`
(`kind/kubectl/helmfile: skipped (--lint-only)`).

## Steps

```
- [ ] 1. Run: ./scripts/setup.sh
- [ ] 2. Run: source scripts/env.sh   (puts .tools/bin, .tools/node/bin and .tools/bats/bin on PATH for this shell)
- [ ] 3. Confirm: task --list         (should print every task with no errors)
```

If `task` is already on `PATH` some other way (e.g. installed via a
package manager), `task setup` does the same thing as step 1 - either
entry point runs the identical idempotent script.

## Rules

- Never hand-install `task`/`actionlint`/`shellcheck`/`shfmt`/`bats`/`uv`/`helm`/`node`/`dir-mcp` some
  other way (Homebrew, apt, nvm, a differently pinned curl command) -
  always go through `scripts/setup.sh` so the version pinned in
  [`scripts/lib/versions.sh`](../../../../scripts/lib/versions.sh) is what
  actually gets used.
- If a pinned version needs bumping, or a tool needs to be added to or
  removed from the toolchain, see the `manage-repo-tooling` skill - do not
  hardcode a version anywhere else.
