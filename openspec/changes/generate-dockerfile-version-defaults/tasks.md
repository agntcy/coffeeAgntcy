# Tasks

## 1. Generator with an offline check mode

- [x] 1.1 Create `scripts/tools/sync_versions.bash` with the logic of `update_node_version.bash` and `update_uv_image.bash` (manifest-list digest fetch and content-type guard, digest records, `@sha256:` rewrite, `engines.node` rewrite, doc sentence rewrite, `NODE_IMAGE_DIGEST` and `UV_IMAGE_DIGEST` overrides, no network when the record already names the pinned version). Verify `task shell:lint` passes for it.
- [x] 1.2 Add the `ARG` default rewrite for `docker/Dockerfile.ui` and `docker/Dockerfile.python-agent`, found by the `ARG` name, and write the `# managed by task versions:sync` line above each when it is missing. Verify a run on a fixture with no default produces the `ARG` and the marker, and a second run changes nothing.
- [x] 1.3 Add `--check`: compute the expected contents of every derived file in a temp directory, compare, print each differing file and `run task versions:sync`, exit non-zero on any difference, and never write to the repo or call the network. Treat a digest record for another version as a difference. Verify with bats that a bumped pin with no sync fails, a synced fixture passes, no file changes, and the answer is the same with the network blocked.
- [x] 1.4 Port the bats tests of `update_node_version.bats` and `update_uv_image.bats` to `scripts/tools/tests/sync_versions.bats`, including the single-platform manifest refusal and the offline short-circuit. Verify `task tests:bash` passes and `task tests:coverage` still covers the new script.

## 2. Switch the callers and remove the old scripts

- [x] 2.1 Add `versions:sync` to `Taskfile.yaml` and remove `tools:sync-node` and `tools:sync-uv`. Verify `task --list` shows `versions:sync` and neither old task.
- [x] 2.2 In `renovate.json`, replace `update_node_version.bash` and `update_uv_image.bash` with `scripts/tools/sync_versions.bash` in the Toolchain `postUpgradeTasks`, keep `fileFilters` covering every file it can change, and reword the two dockerfile-manager rules to say the `ARG` default is generated. In `.github/workflows/renovate.yaml`, change the `RENOVATE_ALLOWED_COMMANDS` regex to allow `sync_versions` and drop `node_version|uv_image`. Verify the regex matches `scripts/tools/sync_versions.bash` and no longer matches the removed names, with a one-line shell test, and `task workflows:lint` passes.
- [x] 2.3 Delete `scripts/tools/update_node_version.bash`, `scripts/tools/update_uv_image.bash` and their bats tests. Verify `rg "update_node_version|update_uv_image|tools:sync-node|tools:sync-uv"` finds only archived OpenSpec changes and the code-review notes.

## 3. Defaults in the Dockerfiles and removal of the build-arg paths

- [ ] 3.1 Add `ARG NODE_VERSION=<pin>` with its marker to `docker/Dockerfile.ui` and `ARG UV_VERSION=<pin>` with its marker to `docker/Dockerfile.python-agent` by running `task versions:sync`, and update the header comments that say the arg is required. Verify `docker build` of one UI image and one Python agent image works with no `--build-arg` and no sourcing, and the base image tag is the pinned version. Status: defaults, markers and header comments are in place, and `docker build --check` plus `docker buildx build --call=outline` pass on both Dockerfiles with the variables unset and show the pinned defaults. The full `docker build` of one UI image and one Python agent image has not been run.
- [x] 3.2 Remove the `NODE_VERSION` and `UV_VERSION` build args and `${VAR:?}` guards from the corto, lungo and recruiter compose files. Verify `docker compose config -q` exits zero in each with `NODE_VERSION` and `UV_VERSION` unset.
- [x] 3.3 Remove the build-arg step from `.github/workflows/docker-build-reusable.yaml` and the `GITHUB_ENV` export for the two pins from `.github/workflows/test-reusable.yaml`, keeping the `setup-uv` step that reads `UV_VERSION` from a step output. Verify `task workflows:lint`, `task workflows:check-permissions` and `task pins:check` pass.
- [x] 3.4 Stop `scripts/env.sh` from exporting `NODE_VERSION` and `UV_VERSION`, keeping the `PATH` export, and change the export test in `scripts/tests/env.bats` to assert neither variable is exported. Verify `task tests:bash` passes.

## 4. The check

- [x] 4.1 In `scripts/checks/check_versions.bash`, run `sync_versions.bash --check` for the copies the generator owns, change `check_node` and `check_uv` from "no default" to "the default equals the pin and the marker line exists", remove `check_compose_args`, `check_ui_callers` and `check_pytest_pins`, and fail a compose build block that passes `NODE_VERSION` or `UV_VERSION` in map or list form. Verify `bash scripts/checks/check_versions.bash` passes on the repo.
- [x] 4.2 Update `scripts/checks/tests/check_versions.bats`: drop the tests for the three removed checks and the build-arg fixtures, and add cases for a default that differs from the pin, a missing marker line, a compose build block passing either arg, and a stale record caught offline. Verify the bats file passes and each new case fails when its check is disabled.

## 5. Documentation

- [x] 5.1 Update `docs/node-version.md`, `docs/tool-versions.md` and `.agents/rules/quality/version-sync.md` to describe the generated defaults, `versions:sync`, the offline check, and the removed build-arg path. Verify `task links:check` and `task dashes:check` pass.
- [x] 5.2 Remove the "source `scripts/env.sh` before an image build" instructions from `TUTORIAL.md`, `CONTRIBUTING.md`, `docker/README.corto.md`, `docker/README.lungo.md`, `docker/README.recruiter.md`, and the app and test READMEs, keeping the line only where `env.sh` is needed for `PATH`. Verify `rg "env\.sh"` over those files shows no image-build instruction, and `task links:check` passes.
- [x] 5.3 Drop the "Breaking for local image builds" section and the "no default" statements from `pr-node-version-consolidation.md`, and describe the generator. Verify the file no longer says a build fails without the arg.

## 6. Integration

- [x] 6.1 Run `task check:all`, `task versions:check`, and a bump rehearsal: change `UV_VERSION` in a scratch branch, run `task versions:sync`, and confirm every derived copy changes and `task versions:check` passes, then confirm a missed sync fails the check with no network.
