# Proposal

## Why

`docker/Dockerfile.ui` and `docker/Dockerfile.python-agent` take
`ARG NODE_VERSION` and `ARG UV_VERSION` with no default, and every compose
service passes them as `${VAR:?...}`. A plain `docker compose build`, and
even `docker compose down` or `ps`, fails until the developer has run
`source scripts/env.sh`. That made the consolidation a breaking change for
local image builds, and it needs the build-arg plumbing in four places:
compose files, `docker-build-reusable.yaml`, `test-reusable.yaml`, and
`scripts/env.sh`.

The version still has to appear in the Dockerfile, because Docker cannot
read `versions.sh`. It already works this way for the `@sha256:` digests:
a human edits `versions.sh`, a generator rewrites the derived copy, and CI
rejects a stale one. The `ARG` default can follow the same pattern, and
`versions.sh` stays the only file a human edits.

## What Changes

- `docker/Dockerfile.ui` gets `ARG NODE_VERSION=<pin>` and
  `docker/Dockerfile.python-agent` gets `ARG UV_VERSION=<pin>`. Each
  default is a derived value, marked with a comment on the line above:
  `# managed by task versions:sync`.
- One entry point, `task versions:sync`, rewrites every derived copy of
  the Node and uv pins: the `ARG` defaults, the image digest records and
  `@sha256:` pins, the `engines.node` floors, and the Node sentences in
  the docs. It replaces `scripts/tools/update_node_version.bash` and
  `scripts/tools/update_uv_image.bash`, and the `tools:sync-node` and
  `tools:sync-uv` tasks.
- `task versions:check` verifies those copies through the generator's
  offline check mode, which compares against the committed digest records
  and never touches the network or the working tree.
- Compose files no longer pass `NODE_VERSION` or `UV_VERSION` build args,
  and the `${VAR:?}` guards go away. `docker-build-reusable.yaml` stops
  passing the build arg. `test-reusable.yaml` stops exporting the two pins
  into `GITHUB_ENV`. The `setup-uv` `version` input and the other pins stay
  as they are.
- `scripts/env.sh` keeps putting the toolchain on `PATH`, and stops
  exporting `NODE_VERSION` and `UV_VERSION`.
- `check_compose_args`, `check_ui_callers` and `check_pytest_pins` are
  removed from `check_versions.bash`. The Node and uv checks change from
  "no default" to "the default equals the pin". A compose build block that
  passes either arg fails, because it would be a second copy.
- Renovate's toolchain `postUpgradeTasks`, `fileFilters` and the
  `RENOVATE_ALLOWED_COMMANDS` regex move from the two removed scripts to
  the new entry point. The rules that disable Renovate's dockerfile
  manager for these two files stay, with an updated reason.
- Docs lose the "Breaking for local image builds" note and the
  `source scripts/env.sh` instructions for image builds.
- **BREAKING** for nobody. Existing `source scripts/env.sh` habits keep
  working, and a plain build now works too. The requirement that a build
  without the arg SHALL fail is reversed on purpose.

## Capabilities

### New Capabilities

### Modified Capabilities

- `repo-tooling`: the UI and Python agent images carry a generated
  default for their pin instead of failing without a build arg; one
  `versions:sync` generator and an offline `--check` mode replace the
  two update scripts and three compose and workflow checks; Renovate
  runs the new generator.

## Impact

- Images: `docker/Dockerfile.ui`, `docker/Dockerfile.python-agent`.
- Compose files: corto, lungo and recruiter.
- Workflows: `.github/workflows/docker-build-reusable.yaml`,
  `.github/workflows/test-reusable.yaml`,
  `.github/workflows/renovate.yaml` (the allowlist regex).
- Toolchain: a new `scripts/tools/sync_versions.bash`, the removal of
  `update_node_version.bash`, `update_uv_image.bash` and their bats
  tests, `scripts/env.sh` and `scripts/tests/env.bats`,
  `scripts/checks/check_versions.bash` and its tests, `Taskfile.yaml`,
  `renovate.json`.
- Docs and rules: `docs/node-version.md`, `docs/tool-versions.md`,
  `docker/README.*.md`, `TUTORIAL.md`, `CONTRIBUTING.md`, the app and
  test READMEs that tell the reader to source `env.sh` before an image
  build, `.agents/rules/quality/version-sync.md`, and
  `pr-node-version-consolidation.md`.
- No Helm chart states either version today, so there is no Helm copy to
  generate.
- The `add-supply-chain-commitment-use-case` and
  `isolate-lungo-integration-tests` changes are unrelated.
