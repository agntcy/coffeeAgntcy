# Tool versions

`scripts/lib/versions.sh` is the only pin for every tool below. This map is where each pin goes. The numbered Node procedure, including every engine file and README sentence, is [node-version.md](node-version.md).

```mermaid
flowchart TD
    pin["scripts/lib/versions.sh"]

    pin --> setup["scripts/setup.sh"]
    setup --> assets["scripts/lib/assets.sh"]
    assets --> sums["scripts/lib/checksums.txt"]
    sums --> bin[".tools/bin"]
    sums --> nodebin[".tools/node"]

    pin --> feci[".github/workflows/fe-ci.yaml"]
    feci --> setupnode["actions/setup-node"]
    pin --> pytest[".github/workflows/test-reusable.yaml"]
    pytest --> setupuv["astral-sh/setup-uv"]

    pin --> sync["task versions:sync"]
    sync --> nodedetail["node-image.txt, engines, Node sentences"]
    sync --> uvimg["scripts/lib/uv-image.txt"]
    sync --> dui["docker/Dockerfile.ui: ARG default and digest"]
    sync --> dpy["docker/Dockerfile.python-agent: ARG defaults and digests"]
    sync --> dmimg["scripts/lib/dir-mcp-image.txt"]
    sync --> dmcompose["lungo and recruiter compose: dir-mcp image line"]
    sync --> dcimg["dir-ctl and dir-apiserver image records, FROM and compose image lines"]
    sync --> denv["upstream apiserver.env snapshot, generated apiserver.env files, Directory version strings"]
    nodedetail --> dui
    uvimg --> dpy
    dmimg --> dpy
    dmimg --> dmcompose
    compose["corto, lungo, and recruiter compose"] --> dui
    compose --> dpy
    reusable[".github/workflows/docker-build-reusable.yaml"] --> dui
    reusable --> dpy

    pin --> helmci[".github/workflows/helm-package-reusable.yaml"]
    helmci --> setuphelm["azure/setup-helm"]

    pin --> npm["scripts/lib/npm_tools.sh"]
    npm --> lock["scripts/lib/npm-tools/package-lock.json"]
    npm --> stamps["OpenSpec skill generatedBy"]

    pin --> check["scripts/checks/check_versions.bash"]
    sync -->|"--check, offline"| check
    check --> allchecks["scripts/checks/check_all.bash"]
    allchecks --> checksci[".github/workflows/checks.yaml"]
```

## Download

`scripts/setup.sh` sources `scripts/lib/versions.sh`. `scripts/lib/assets.sh` turns the pin into a download URL. `scripts/lib/checksums.txt` must already hold that URL's SHA-256, or `setup.sh` refuses the download.

These pins stop at `.tools/bin`: actionlint, bats, shellcheck, shfmt, and task. Helm, the uv CLI, and the Node tarball use the same download. Helm's CI reader and the uv image are below. The Node tarball unpacks into `.tools/node`, and its image path is [node-version.md](node-version.md).

`task tools:checksums` rewrites `scripts/lib/checksums.txt` after a pin bump. Renovate runs that script from the toolchain `postUpgradeTasks` in `renovate.json`. `.github/workflows/renovate.yaml` allowlists the command.

## Node image

`docker/Dockerfile.ui` declares `ARG NODE_VERSION=<pin>` before its `FROM`, with `# managed by task versions:sync` on the line above. That default is a derived copy, written by `task versions:sync` like the digest, so a plain `docker compose build` or `docker build` works with nothing sourced and `scripts/env.sh` is needed only for `PATH`. No compose file and no workflow passes `NODE_VERSION` as a build arg. `.github/workflows/fe-ci.yaml` passes the pin to `actions/setup-node`. `task versions:sync` also writes `scripts/lib/node-image.txt`, the image digest, the `engines.node` floors, and the Node sentences. The file list is [node-version.md](node-version.md).

## uv image

`docker/Dockerfile.python-agent` declares `ARG UV_VERSION=<pin>` before the first `FROM`, with the same marker line above it, and builds `FROM astral/uv:${UV_VERSION}-python3.13-trixie-slim@<digest>`. These compose files build it with no version build arg:

- `coffeeAGNTCY/coffee_agents/corto/docker-compose.yaml`
- `coffeeAGNTCY/coffee_agents/lungo/docker-compose.yaml`
- `coffeeAGNTCY/coffee_agents/recruiter/docker/docker-compose.yaml`

`.github/workflows/docker-build-reusable.yaml` passes none either. `python3.13-trixie-slim` stays a literal.

The uv CLI that CI itself runs comes from `astral-sh/setup-uv` in `.github/workflows/test-reusable.yaml`, `.github/workflows/python-lint.yaml`, and `.github/workflows/renovate.yaml`. Each workflow reads `UV_VERSION` from `scripts/lib/versions.sh` in an earlier step, writes it to a step output, and passes `version: ${{ steps.<id>.outputs.UV_VERSION }}`, because editors cannot see a variable set through `GITHUB_ENV`. The check also accepts `version: ${{ env.UV_VERSION }}`. `task versions:check` fails a `setup-uv` step with no version or a literal one.

Python agent images used uv 0.11.16 before this pin took over the `FROM` line. They now build on `UV_VERSION`, so the uv that runs `uv sync --locked` is a newer 0.x minor. Mention it in the release notes migration block.

`task versions:sync` (`scripts/tools/sync_versions.bash`) writes the `ARG UV_VERSION` default, `scripts/lib/uv-image.txt`, and the `@sha256:` on that `FROM` line. The last two are the manifest-list digest of `astral/uv:<UV_VERSION>-python3.13-trixie-slim`. Renovate runs that script on a `versions.sh` bump.

`DIRCTL_VERSION` (`v<major>.<minor>.<patch>`) is the version of one agntcy/dir release, whose `dirctl` binary, `dir-ctl` image and `dir-apiserver` image share a tag. `task versions:sync` rewrites the `dir-ctl` `FROM` line in `docker/Dockerfile.python-agent` and the `dir-apiserver` `image:` line in the lungo and recruiter compose files (tag and digest, records `scripts/lib/dir-ctl-image.txt` and `scripts/lib/dir-apiserver-image.txt`), the `DIRCTL_VERSION` constant of the recruiter integration tests, the Directory version the lungo UI shows (the two Helm values files, `.env.example` and `urls.ts`), the release download hint of `push_oasf_records.sh`, and the Directory version in the lungo Directory integration doc and the recruiter README. The Directory API server settings are the upstream `install/docker/apiserver.env` at that tag, kept unmodified in `scripts/lib/dir-apiserver-upstream.env` (fetched only when its first line names another tag). Each `apiserver.env` is generated from it with the overlay `apiserver.overrides.env` next to it, which holds only our deviations; an overlay key that the upstream file does not have fails the run. Renovate bumps `DIRCTL_VERSION` and runs the sync, and its own `dir-ctl` and `dir-apiserver` image updates are disabled so the copies cannot drift. A Directory upgrade is therefore one reviewed PR whose diff shows the upstream settings change in the snapshot.

The dir-mcp image works the same way for `DIR_MCP_VERSION`. The same sync writes the `ARG DIR_MCP_VERSION` default and the `@sha256:` on the dir-mcp `FROM` line in `docker/Dockerfile.python-agent`, `scripts/lib/dir-mcp-image.txt`, and the `image:` line of the `dir-mcp-server` service in the lungo and recruiter compose files, which cannot read an `ARG`. The record holds the manifest-list digest of `ghcr.io/agntcy/dir-mcp:<DIR_MCP_VERSION>`, read from ghcr.io only when the record is for another version. Each default and each compose line has a `# managed by task versions:sync` comment above it. Renovate's dockerfile and docker-compose managers are disabled for the dir-mcp image, so a `DIR_MCP_VERSION` bump is the only way its pins change. The docs name the image without a tag. `DIR_MCP_VERSION` is a plain `<major>.<minor>.<patch>` version: the sync refuses a build suffix such as `-mcp.1` before it writes any file, and Renovate proposes plain releases only.

## Cluster tools

`DIRCTL_VERSION`, `KIND_VERSION`, `KUBECTL_VERSION` (all with their leading `v`, as in the download URLs) and `HELMFILE_VERSION` pin the tools of the kind cluster tests of the Helm charts. Only the full setup installs them, each with a stamp in `.tools/stamps/`. No other file carries a copy of them.

## Helm CI

The Helm binary installed above is `HELM_VERSION`, including its leading `v`, because the get.helm.sh archive name contains it. `.github/workflows/helm-package-reusable.yaml` sources the same pin and passes `${HELM_VERSION#v}` to `azure/setup-helm`. The action prefixes `v` again before it downloads `helm-v<version>-...`.

## npm pins

`OPENSPEC_VERSION` and `RENOVATE_VERSION` do not go through `scripts/lib/assets.sh`. `scripts/lib/npm_tools.sh` writes their `package.json` from the pins. `task tools:npm-lock` rewrites `scripts/lib/npm-tools/package-lock.json`. `scripts/setup.sh` runs `npm ci` from that lockfile.

Each OpenSpec skill `generatedBy` stamp equals `OPENSPEC_VERSION`. Those files are `.agents/skills/openspec-*/SKILL.md`. `task tools:sync-openspec` (`scripts/tools/update_openspec_skills.bash`) regenerates them: it installs the pinned openspec from the committed lockfile into a temp dir (`npm ci --ignore-scripts`) and runs `openspec update`. It does nothing when every stamp already matches. Renovate runs it after `update_npm_lock.bash`, and `.github/workflows/renovate.yaml` allowlists the command.

## Not covered

A tag that moves under the same version number is not caught. A digest in `scripts/lib/node-image.txt` or `scripts/lib/uv-image.txt` stays as written until the version changes, because the check compares versions, not what the registry serves today. A new `NODE_VERSION` or `UV_VERSION` changes the tag, and `task versions:sync` then fetches the digest again. Re-fetching a digest for an unchanged tag is out of scope.

## Check

`docker/Dockerfile.ui` is the only Node image that must carry the digest in `scripts/lib/node-image.txt`. `scripts/tools/sync_versions.bash` records a digest only when the registry answers with a manifest list or an OCI index. `.github/workflows/helm-push.yaml` and `.github/workflows/docker-build-push.yaml` list `scripts/lib/versions.sh` in their pull request path filters, so a pin bump runs them. The rule in [.agents/rules/quality/version-sync.md](../.agents/rules/quality/version-sync.md) lists how the check reads each file.

`scripts/checks/check_versions.bash` (`task versions:check`) reads `scripts/lib/versions.sh` and fails when any pin above has a second copy: a literal install, a compose or workflow build that passes `NODE_VERSION`, `UV_VERSION` or `DIR_MCP_VERSION` as a build arg, a lockfile version, a `generatedBy` stamp, a doc that names a versioned dir-mcp image tag, or a derived copy of the Node, uv or dir-mcp pin that disagrees. It checks the derived copies (the `ARG` defaults and marker lines, the digests and their records, the compose image lines, the `engines.node` floors, and the Node sentences) by running `scripts/tools/sync_versions.bash --check`. That mode compares against what a sync would write, names each file that differs, and needs no network. `scripts/checks/check_all.bash` runs it. `.github/workflows/checks.yaml` runs `task check:all`.
