# Design

## Context

`scripts/tools/sync_versions.bash` already generates the Node and uv copies: an `ARG` default with a `# managed by task versions:sync` marker, a digest record under `scripts/lib/` (`uv-image.txt`, `node-image.txt`), and the `@sha256:` of the matching `FROM`. `check_versions.bash` verifies the consumers, the generator's check mode verifies the generated files offline, and Renovate runs the generator as a post-upgrade task of the Toolchain group and keeps its dockerfile manager off the generated lines. See proposal.md for why dir-mcp joins it.

What differs for dir-mcp:

- The image is on ghcr.io. The generator's digest lookup is written for Docker Hub (`auth.docker.io`, `registry-1.docker.io`). Checked: ghcr.io gives an anonymous pull token, and `GET /v2/agntcy/dir-mcp/manifests/1.3.9` returns `application/vnd.oci.image.index.v1+json` with `docker-content-digest: sha256:0cdea510...`, the digest already pinned.
- Three consumers are not Dockerfiles: the lungo and recruiter compose files, which cannot read an `ARG`, and docs that quote the tag.
- The image tag equals `DIR_MCP_VERSION` (no `v` prefix), and the digest record parser already accepts plain `x.y.z`. The project no longer publishes `-mcp.<build>` tags, so the parser needs no change.

## Goals / Non-Goals

**Goals:**
- `DIR_MCP_VERSION` is the only hand-edited dir-mcp version, and every image copy is derived from it.
- A Renovate bump of `DIR_MCP_VERSION` produces a PR that already passes `task versions:check`.
- The check mode stays offline and the sync stays idempotent, as for uv and node.

**Non-Goals:**
- The Renovate `versioning` regex for `-mcp.<build>` and the spec scenarios that mention `1.3.8-mcp.1` stay as they are. They describe how Renovate orders releases, not an image copy, so a cleanup is a separate change.
- dir-ctl, dir-apiserver, zot and the other compose images stay Renovate-managed.
- No new generator script: the logic goes into `sync_versions.bash`.

## Decisions

1. **Compose files get literal rewrites (chosen by the user, approach 1).** The sync rewrites the `image:` line of the `dir-mcp-server` service in both compose files, with a `# managed by task versions:sync` comment on the line above. Rejected: interpolating `${DIR_MCP_IMAGE}` from a generated `.env` (breaks `docker compose up` without the file, and hides the digest from the pin check), and generating the Dockerfile only (leaves the drift this change removes).

2. **The Dockerfile uses an `ARG`, like uv.** `ARG DIR_MCP_VERSION=<version>` goes before the first `FROM`, next to `ARG UV_VERSION`, with the marker above it, and the `FROM` reads `ghcr.io/agntcy/dir-mcp:${DIR_MCP_VERSION}@sha256:<digest>`. The generator reuses `rewrite_arg_default` and `rewrite_from_digest`.

3. **The digest lookup takes a registry, not a hard-coded one.** `fetch_manifest_list_digest` gains a registry parameter selecting the token URL and the registry host (Docker Hub or ghcr.io). The content-type check that refuses single-platform manifests stays shared, so one rule covers every registry.

4. **A digest record per image, a new compose rewrite helper.** `scripts/lib/dir-mcp-image.txt` holds `<version> sha256:<digest>` in the existing record format. A new `rewrite_compose_image` helper replaces the digest-pinned dir-mcp `image:` line, keyed by the image name, and fails the sync loudly when a compose file has no such line.

5. **The docs drop the tag (my call).** The three doc lines that quote `ghcr.io/agntcy/dir-mcp:<tag>` are reworded to name the image without a version ("the pinned dir-mcp image"). That removes a copy instead of generating it, and the check only has to reject a versioned mention. Alternative not taken: a marker sentence like the Node docs, which adds a rewrite per doc for no reader benefit.

6. **`check_versions.bash` gets `check_dir_mcp` (my call on the split).** It checks what the generator cannot: the Dockerfile `FROM` uses `${DIR_MCP_VERSION}` and no numeric tag, no compose build block passes the arg, and no doc names a versioned tag. Stale content is the generator's check mode, as for uv.

7. **Renovate: two disable rules and wider file filters.** Disable the dockerfile manager for the `ghcr.io/agntcy/dir-mcp` package in `docker/Dockerfile.python-agent`, and the docker-compose manager for the same package in the two compose files, with descriptions like the uv rule. Add the record and the two compose files to the `fileFilters` of the Toolchain rule. The post-upgrade command list already contains `sync_versions.bash`.

## Risks / Trade-offs

- **ghcr.io must be reachable in the Renovate runner.** The sync only fetches when the record is missing or stale, and a failed fetch stops the run without writing, so a bump PR fails visibly instead of carrying a stale digest.
- **The compose literals are still copies.** They are generated and verified in check mode, but a hand edit is caught only by `task versions:check`, as with the uv `FROM` today.
- **A Renovate package-name match could miss.** The disable rules match on the package name the managers report for the ghcr image. The tasks include running the rule against the real files to confirm no dir-mcp bump is proposed.
- **Docs lose the concrete tag.** Readers no longer see the version in the README, and `versions.sh` is where to look. The docs sentence says so.

## Open Questions

None that change what gets built.
