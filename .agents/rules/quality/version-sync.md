---
name: version-sync
description: >-
  Every pin in scripts/lib/versions.sh is the only copy of that tool.
  Installs read it. Dockerfile ARG defaults, image digests, and other
  literals that cannot read the variable are generated from it by
  task versions:sync and checked by task versions:check. Apply when
  changing a pin, a Node or uv install, docker/Dockerfile.ui,
  docker/Dockerfile.python-agent, a compose build or dir-mcp image line,
  a frontend engines field, or a doc that states the Node version or
  names a dir-mcp image tag.
---

# Version sync

## Rule

`NODE_VERSION` in
[`scripts/lib/versions.sh`](../../../scripts/lib/versions.sh) is the only
Node.js version this repo pins. Every install reads that variable:

- [`scripts/setup.sh`](../../../scripts/setup.sh) installs `.tools/node`
  from it.
- Frontend CI
  ([`.github/workflows/fe-ci.yaml`](../../../.github/workflows/fe-ci.yaml))
  sources the file and passes the value to `actions/setup-node`.
- [`docker/Dockerfile.ui`](../../../docker/Dockerfile.ui) declares
  `ARG NODE_VERSION=<NODE_VERSION>` before its `FROM`, with
  `# managed by task versions:sync` on the line above. A human never
  edits that default. No compose file and no workflow passes
  `NODE_VERSION` as a build arg, so a plain `docker compose build` works
  with nothing sourced.

Consumers that cannot read a shell variable match the same pin.
[`task versions:sync`](../../../Taskfile.yaml) rewrites them from
`NODE_VERSION`:

- The `ARG NODE_VERSION` default and its marker line in
  `docker/Dockerfile.ui`.
- [`scripts/lib/node-image.txt`](../../../scripts/lib/node-image.txt) and
  the `@sha256:` in `docker/Dockerfile.ui` are the manifest-list digest of
  `node:<NODE_VERSION>-alpine`. Docker pulls by digest, so a tag change
  that leaves the old digest in place still runs the old Node.
- Both frontend `package.json` files, and the root `engines` object in
  each lockfile, set `engines.node` to `>=` plus `NODE_VERSION`.
- `TUTORIAL.md`, both app READMEs, and both frontend READMEs state that
  version and name `NODE_VERSION`.

`task versions:check`
([`scripts/checks/check_versions.bash`](../../../scripts/checks/check_versions.bash))
fails when any of those drift. It has one function per pin in
`versions.sh`, and it runs inside `task check:all`. For the copies
`versions:sync` writes it runs
[`scripts/tools/sync_versions.bash --check`](../../../scripts/tools/sync_versions.bash),
which builds the expected files in a temp directory, compares them with
the committed ones, names each file that differs, and never writes or
uses the network. The writer and the checker are one script, so they
cannot disagree.

The same check covers the other pins. The map of every pin is [docs/tool-versions.md](../../../docs/tool-versions.md), and the Node procedure is [docs/node-version.md](../../../docs/node-version.md).

- `docker/Dockerfile.python-agent` declares
  `ARG UV_VERSION=<UV_VERSION>` before its first `FROM`, under the same
  marker line. `scripts/lib/uv-image.txt` and the `@sha256:` on that
  `FROM` line are the manifest-list digest of
  `astral/uv:<UV_VERSION>-python3.13-trixie-slim`. `task versions:sync`
  rewrites the default and the digest. `python3.13-trixie-slim` stays a
  literal.
- The same Dockerfile declares `ARG DIR_MCP_VERSION=<DIR_MCP_VERSION>`
  before its first `FROM`, under the marker line, and the dir-mcp `FROM`
  reads `ghcr.io/agntcy/dir-mcp:${DIR_MCP_VERSION}@sha256:<digest>`.
  `scripts/lib/dir-mcp-image.txt`, that digest and the literal `image:`
  line of the `dir-mcp-server` service in the lungo and recruiter compose
  files (each under the marker line) are the manifest-list digest of
  `ghcr.io/agntcy/dir-mcp:<DIR_MCP_VERSION>`. `task versions:sync`
  rewrites them. No doc names a versioned dir-mcp image tag: a doc says
  "the pinned dir-mcp image". `CHANGELOG.md` records released tags and is
  exempt. `DIR_MCP_VERSION` is a plain `<major>.<minor>.<patch>` version:
  the sync refuses a `-mcp.<build>` suffix before it writes any file, and a
  `DIR_MCP_VERSION` literal in any other Dockerfile fails the check.
- `DIRCTL_VERSION` (`v<major>.<minor>.<patch>`) is one agntcy/dir release:
  the `dir-ctl` `FROM` line, the `dir-apiserver` compose `image:` lines
  (tag and digest, records `scripts/lib/dir-ctl-image.txt` and
  `scripts/lib/dir-apiserver-image.txt`), the recruiter test constant, the
  Directory version strings the lungo UI shows, the `push_oasf_records.sh`
  download hint and the Directory version in two docs are copies written by
  `task versions:sync`. Each `apiserver.env` is generated from the upstream
  file `scripts/lib/dir-apiserver-upstream.env` plus the overlay
  `apiserver.overrides.env` next to it: edit the overlay, never the
  generated file.
- Helm CI
  ([`.github/workflows/helm-package-reusable.yaml`](../../../.github/workflows/helm-package-reusable.yaml))
  sources `HELM_VERSION` and passes it without the leading `v`. Only the
  `azure/setup-helm` step's `version:` input is checked, so another
  action's `version:` input in that file is not a Helm pin.
- Every `astral-sh/setup-uv` step in `.github/workflows/` passes
  `version: ${{ env.UV_VERSION }}` (or
  `${{ steps.<id>.outputs.UV_VERSION }}`), and its workflow exports
  `UV_VERSION` from `scripts/lib/versions.sh` first. A step with no
  `version:` input or a literal one fails the check, because the action
  would install its own choice of uv.
- No compose `build:` block, and no workflow `build-args:` or
  `extra_build_args:` block, passes `NODE_VERSION`, `UV_VERSION` or `DIR_MCP_VERSION`, as a
  map entry, a list item, quoted or bare. The value would be a second
  copy of the Dockerfile default. The message names the line that opens
  the block. A workflow job that happens to be called `build:` is not a
  block, and a pin named outside a build block (for example under
  `environment:`) is not a build arg.
- The npm tools lockfile records `OPENSPEC_VERSION` and
  `RENOVATE_VERSION`. Each OpenSpec skill `generatedBy` stamp equals
  `OPENSPEC_VERSION`. After an openspec bump, `task tools:sync-openspec`
  regenerates the stamps, and Renovate runs the same script.
- actionlint, bats, shellcheck, shfmt, and task are installed only by
  `scripts/setup.sh` and `scripts/lib/assets.sh`, which read the
  variables. Any other install of one of them in a workflow or
  Dockerfile fails the check, at any version: a package manager line
  (`apt-get`, `apk`, `brew`, `pip`, `npm`, `go install`, `snap`, `asdf`,
  ..., with flags before the verb allowed) that names it, the
  taskfile.dev install script, or a release download. So does a `uses:`
  of an action that installs one of them (for example
  `ludeeus/action-shellcheck`), whatever its tag, because it brings a
  second copy, and a pre-commit `repo:` that ships one. So does a tool
  name directly followed by a version (`shellcheck-v0.10.0`,
  `koalaman/shellcheck:v0.10.0`, `shellcheck 0.10.0`), and a literal
  assigned to a tool pin (`SHELLCHECK_VERSION: 0.10.0`). A tool name and
  an unrelated version that only share a line do not fail.
  Lines ending in `\` are joined first, so a package name on a
  continuation line is seen. Full-line and trailing `# ...` comments
  are skipped.
- That install check scans workflows, composite actions, Dockerfiles,
  `Taskfile*.y(a)ml`, compose files, `.pre-commit-config.yaml`, and
  shell scripts under `scripts/`. `scripts/setup.sh`,
  `scripts/lib/assets.sh`, `scripts/lib/versions.sh`, and
  `scripts/checks/` are exempt. It matches known shapes, not every way
  to install a tool: an unversioned tool image (`koalaman/shellcheck:stable`),
  a download from a mirror with no version, and a Node, uv, or Helm
  install that is not an action, an image, an `ARG`, or a version
  manager are not caught. Review those by hand.
- [`scripts/lib/checksums.txt`](../../../scripts/lib/checksums.txt) holds
  one SHA-256 for every archive URL that
  [`scripts/lib/assets.sh`](../../../scripts/lib/assets.sh) builds from
  the pins. The check lists those URLs from `assets.sh` and fails on a
  URL with no 64-hex checksum, and on a line no pin produces. After any
  bump of a downloaded tool, run `task tools:checksums`.
- The check compares versions. It does not notice a registry tag that
  moves under the same version, so a digest file stays as written until
  its version changes.

How the check reads a file, so a wrong shape fails and a harmless one
does not:

- Full-line comments are dropped before any match. A comment can neither
  satisfy a check (a `# . scripts/lib/versions.sh` line is not a source
  step) nor trip one.
- An action's version input is read per step. `actions/setup-node`
  needs `node-version:` and `azure/setup-helm` needs `version:`, each as
  `${{ env.<PIN> }}` or `${{ steps.<id>.outputs.<name> }}`. A missing
  input, a literal (including `v26.13.1`), another expression such as a
  matrix value, or `node-version-file:` fails. An inline flow mapping, a
  `with:` block before `uses:`, a quoted action, and a different case of
  the action name count. Every workflow is scanned, and so is any
  `HELM_VERSION` or `NODE_VERSION` literal assignment. A version manager
  install (`nvm install 20.1.0`) at a literal fails.
- A compose service that builds one of the two generated Dockerfiles and
  passes no version arg is fine. The Dockerfile default supplies it.
- Any `FROM node:` or `image: node:` line (with `--platform` flags, a
  `docker.io/library/` prefix, or quotes) must use `${NODE_VERSION}`.
  Only `docker/Dockerfile.ui` carries the digest in
  `scripts/lib/node-image.txt`, because another Node variant has its own.
  The sync check requires that digest, and a digest-pinned `FROM node:`
  line, in `docker/Dockerfile.ui`.
- A generated `ARG NODE_VERSION=<pin>` or `ARG UV_VERSION=<pin>` line is
  not a literal install, but only when the marker line is directly above
  it. The same line under any other comment still fails, and so does a
  default that is not the current pin.
- The root `engines.node` floor is the first one in a lockfile, before
  any `node_modules/` entry. A root entry with no `>=` floor is an error,
  never a dependency's floor. The sync check reads it that way.
- A derived file is compared byte for byte, so a hand edit of a digest
  record (including its header comment) is a difference. Run
  `task versions:sync` to put it back.
- Every OpenSpec skill has a `generatedBy` stamp, quoted or not.
- The generator accepts a digest only from a manifest list or an OCI
  index, read from the last response, and refuses a single-platform
  manifest.
- A change to `scripts/lib/versions.sh` alone runs the Helm and image
  build workflows on a pull request, because both list it in their path
  filters.

Renovate's dockerfile manager is disabled for the `astral/uv` and
`ghcr.io/agntcy/dir-mcp` packages in `docker/Dockerfile.python-agent`
only. The dir-ctl `FROM` line in that file stays managed. Its
docker-compose manager is disabled for the dir-mcp image in the lungo and
recruiter compose files. A `UV_VERSION` or `DIR_MCP_VERSION` bump still
refreshes the digest and the copies: the toolchain post-upgrade tasks run
`scripts/tools/sync_versions.bash`.

Renovate's dockerfile manager would resolve the generated `ARG` default
into the `FROM` line and open its own bump, or rewrite the line into a
number, so `docker/Dockerfile.ui` is disabled for that manager in
[`renovate.json`](../../../renovate.json). A `NODE_VERSION` bump still
refreshes the default and the digest: the toolchain post-upgrade tasks run
`scripts/tools/sync_versions.bash`, which `RENOVATE_ALLOWED_COMMANDS` in
[`.github/workflows/renovate.yaml`](../../../.github/workflows/renovate.yaml)
allows.

`docker/Dockerfile.python-agent` does not install Node. The check fails if
a Dockerfile or workflow starts installing a different version. It does
not add a Node install there.

## Why

A second copy of the Node version drifts. Renovate was bumping the
workflow, the image tag, and `NODE_VERSION` in different pull requests,
and nothing failed when they disagreed. Reading the variable removes the
copies that can read it. The check keeps the copies that cannot.

## How to apply

- Change `NODE_VERSION` only in `scripts/lib/versions.sh`. Then run
  `task tools:checksums` (the Node tarball hashes) and
  `task versions:sync`, and review the digest against
  `docker buildx imagetools inspect node:<version>-alpine`. Then run
  `task versions:check`.
- Do not put a Node version literal in a workflow `node-version:`, a
  `FROM node:` tag, or a build arg, and do not edit a generated `ARG`
  default by hand.
- After bumping `UV_VERSION`, run `task versions:sync`, and review the
  digest against
  `docker buildx imagetools inspect astral/uv:<version>-python3.13-trixie-slim`.
  Then run `task versions:check`.
- After bumping `DIR_MCP_VERSION`, run `task tools:checksums` (the
  binary hashes) and `task versions:sync`, and review the digest against
  `docker buildx imagetools inspect ghcr.io/agntcy/dir-mcp:<version>`.
  Then run `task versions:check`. Do not edit the `dir-mcp-server` image
  lines by hand.
- An image build needs no setup. `scripts/env.sh` is only for putting
  `.tools/*` on `PATH`, and it exports no pin.
- See the `checking-version-sync` skill for the check workflow.
