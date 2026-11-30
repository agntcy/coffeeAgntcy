# Node version

`NODE_VERSION` in `scripts/lib/versions.sh` is the only pin. Edit that file, then let the steps below copy it. Do not write the version anywhere else. The map of every pin is [tool-versions.md](tool-versions.md).

```mermaid
flowchart TD
    pin["0 scripts/lib/versions.sh"]

    pin --> setup["1 scripts/setup.sh"]
    setup --> assets["scripts/lib/assets.sh"]
    assets --> checksums["scripts/lib/checksums.txt"]
    checksums --> toolsnode[".tools/node"]

    pin --> feci["2 .github/workflows/fe-ci.yaml"]
    feci --> setupnode["actions/setup-node"]

    pin --> byhand["4 Taskfile.yaml: tools:checksums, then versions:sync"]
    pin --> reno["4 renovate.json bumps the pin"]
    reno --> allow[".github/workflows/renovate.yaml"]
    byhand --> updsum["5 scripts/tools/update_checksums.bash"]
    allow --> updsum
    updsum --> checksums
    byhand --> sync["5 scripts/tools/sync_versions.bash"]
    allow --> sync
    sync --> image["scripts/lib/node-image.txt"]
    sync --> dockerfile["3 docker/Dockerfile.ui: ARG default and @sha256"]
    image --> dockerfile
    sync --> engines["frontend package.json and package-lock.json, both apps"]
    sync --> docs["TUTORIAL.md, both app READMEs, both frontend READMEs"]

    compose["corto and lungo docker-compose.yaml"] --> dockerfile
    reusable[".github/workflows/docker-build-reusable.yaml"] --> dockerfile

    pin --> checker["6 scripts/checks/check_versions.bash"]
    toolsnode --> checker
    setupnode --> checker
    sync -->|"--check, offline"| checker
    checker --> allchecks["scripts/checks/check_all.bash"]
    allchecks --> checksci[".github/workflows/checks.yaml"]
```

## 0. Pin

`scripts/lib/versions.sh` sets `NODE_VERSION`. The `# renovate: datasource=node-version` comment above it is what Renovate matches.

## 1. Install the toolchain

`scripts/setup.sh` sources `scripts/lib/versions.sh`.

`scripts/lib/assets.sh` turns `NODE_VERSION` into the nodejs.org tarball URL. `scripts/lib/checksums.txt` must already contain that URL's SHA-256. `scripts/setup.sh` refuses the download otherwise, then unpacks it into `.tools/node`.

`scripts/env.sh` only puts `.tools/node/bin` and the other tool directories on `PATH`. It exports no version, and no image build needs it.

## 2. Frontend CI

`.github/workflows/fe-ci.yaml` sources `scripts/lib/versions.sh` and passes the value to `actions/setup-node`.

## 3. UI image

`docker/Dockerfile.ui` declares `ARG NODE_VERSION=<pin>` before the first `FROM`, with the comment `# managed by task versions:sync` on the line above it, and uses it in `FROM node:${NODE_VERSION}-alpine@<digest>`. Nobody edits that default by hand. Step 5 writes it from `versions.sh`, like the digest.

No caller passes the version in, so a plain `docker compose build` or `docker build` works with nothing sourced:

- Local: `coffeeAGNTCY/coffee_agents/corto/docker-compose.yaml` and `coffeeAGNTCY/coffee_agents/lungo/docker-compose.yaml` pass no `NODE_VERSION`.
- CI image build: `.github/workflows/docker-build-push.yaml` calls `.github/workflows/docker-build-reusable.yaml`, which passes no `NODE_VERSION` either.
- Python tests: the integration tests run `docker compose`, which builds with the same default.

A build arg would be a second copy of the version, so the check fails any compose `build:` block or workflow `build-args:` that passes one.

## 4. Bump

Change `NODE_VERSION` only in `scripts/lib/versions.sh`.

By hand, run `task tools:checksums` and then `task versions:sync` (`Taskfile.yaml`).

Renovate does the same on a branch. `renovate.json` (`customManagers`) bumps the pin. Its toolchain `postUpgradeTasks` runs `scripts/tools/update_checksums.bash` and `scripts/tools/sync_versions.bash`. `.github/workflows/renovate.yaml` allowlists those commands. The same `renovate.json` disables the dockerfile manager for `docker/Dockerfile.ui`, so Renovate does not open its own Node bump from the `ARG` default or rewrite `${NODE_VERSION}` into a number.

## 5. Rewrite the copies that cannot source the pin

`scripts/tools/update_checksums.bash` (`task tools:checksums`) refreshes `scripts/lib/checksums.txt`, which step 1 requires for the new tarball.

`scripts/tools/sync_versions.bash` (`task versions:sync`) reads `NODE_VERSION`. If `scripts/lib/node-image.txt` is missing or names another version, it fetches the `node:<version>-alpine` manifest-list digest. It then writes:

- `scripts/lib/node-image.txt` (version and digest)
- the `ARG NODE_VERSION=<pin>` default and its marker line in `docker/Dockerfile.ui`
- the `@sha256:` in `docker/Dockerfile.ui`
- the root `engines.node` floor (`>=` plus the pin) in `coffeeAGNTCY/coffee_agents/corto/exchange/frontend/package.json`, `coffeeAGNTCY/coffee_agents/corto/exchange/frontend/package-lock.json`, `coffeeAGNTCY/coffee_agents/lungo/frontend/package.json`, and `coffeeAGNTCY/coffee_agents/lungo/frontend/package-lock.json`
- the Node.js sentence in `TUTORIAL.md`, `coffeeAGNTCY/coffee_agents/corto/README.md`, `coffeeAGNTCY/coffee_agents/lungo/README.md`, `coffeeAGNTCY/coffee_agents/corto/exchange/frontend/README.md`, and `coffeeAGNTCY/coffee_agents/lungo/frontend/README.md`

The same script handles the uv image, so one run refreshes both pins. If every record already names its pin and those files already agree, it exits without contacting the registry.

## 6. Check

`scripts/checks/check_versions.bash` (`task versions:check` in `Taskfile.yaml`) reads `scripts/lib/versions.sh` and fails when an install in steps 1 to 3 uses a literal, or when a build passes the version as a build arg. For the copies step 5 writes, it runs `scripts/tools/sync_versions.bash --check`. That mode builds what a sync would write in a temp directory, compares it with the committed files, names each file that differs, and tells the reader to run `task versions:sync`. It never writes to the repo and never uses the network, so a stale digest record is caught offline. The same script also checks the other pins in `versions.sh`.

`scripts/checks/check_all.bash` runs that check. `.github/workflows/checks.yaml` runs `task check:all`.
