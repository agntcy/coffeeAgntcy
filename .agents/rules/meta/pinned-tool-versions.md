---
name: pinned-tool-versions
description: >-
  scripts/lib/versions.sh is the single source of truth for every tool
  version this repo installs locally into .tools/bin/ (the npm tools'
  package.json is generated from it, next to a committed lockfile);
  scripts/setup.sh's install-or-skip check for each tool must compare the
  installed version against that pin (or the recorded install stamp for a
  tool that cannot report its version), not just whether the binary exists,
  and every archive or binary it downloads must match a SHA-256 pinned in
  scripts/lib/checksums.txt. Apply whenever adding, updating, or removing a
  pinned tool - see the `manage-repo-tooling` skill for the checklists this
  backs.
---

# Pinned tool versions

## Rule

Every tool this repo installs into `.tools/bin/` has its version pinned
exactly once, in
[`scripts/lib/versions.sh`](../../../scripts/lib/versions.sh) - the one file
to read to see which versions the repo runs, and the one to edit to change
them. That includes the npm tools (openspec, renovate): their `package.json`
is not committed but generated from those variables
([`scripts/lib/npm_tools.sh`](../../../scripts/lib/npm_tools.sh)).
[`scripts/setup.sh`](../../../scripts/setup.sh)'s install-or-skip check for
each tool must compare the *installed* version against that pin (via
`version_matches`, not just `[ -x "$BIN_DIR/$tool" ]`) and reinstall on any
mismatch. A tool whose binary cannot report its own version, or reports it
in a format that differs per release (`dir-mcp`, and `kind`, `kubectl` and
`helmfile`, which only the full setup installs), is the exception: `setup.sh` records the installed version in
`.tools/stamps/<tool>` and compares that record with the pin instead,
reinstalling when it is missing or differs.

Every archive `setup.sh` downloads directly is also pinned by SHA-256, in
[`scripts/lib/checksums.txt`](../../../scripts/lib/checksums.txt) (one
`<sha256>  <url>` line per archive, for every supported OS/arch). `setup.sh`
fetches through `FETCH_VERIFIED` (in
[`scripts/lib/fetch.sh`](../../../scripts/lib/fetch.sh)), which fails closed
on a mismatch or on a URL with no pinned line. The URLs themselves come from
[`scripts/lib/assets.sh`](../../../scripts/lib/assets.sh), shared with the
generator, so the two cannot drift. Regenerate with `task tools:checksums`,
which first verifies each `dir-mcp` asset against its published sigstore
bundle (signer: the dir-mcp release workflow at the pinned tag) using a
hash-pinned verifier, so only signature-verified assets get a pinned hash.
The verifier's requirements file is regenerated with
`task tools:sigstore-lock` (`--exclude-newer "14 days"`, so even its
transitive packages are at least two weeks old), and the verifier's venv is
created with `--no-python-downloads`, so a machine without a suitable
Python fails loudly instead of fetching an unpinned interpreter.
npm tools are installed with `npm ci --ignore-scripts` from the committed
[`package-lock.json`](../../../scripts/lib/npm-tools/package-lock.json), so
every transitive package is integrity-checked; `npm ci` fails if the lockfile
no longer matches the versions.sh pins, and `setup.sh` reinstalls whenever the
lockfile changes, not only when a tool's own version does. Regenerate it with
`task tools:npm-lock`.

## Why

A pin that `setup.sh` doesn't check for drift is a pin in name only:
bumping `scripts/lib/versions.sh` would silently do nothing on any machine
that already has the old binary at `.tools/bin/`, since presence alone
would satisfy the old check. `version_matches` strips a leading `v` from
both sides before comparing, because tools are inconsistent about printing
one (`shfmt --version` prints a leading `v`; `task --version` does not,
for a pin that includes the `v`).

A version pin alone trusts whatever the download URL serves on the day of
install: a re-tagged release, a compromised release asset, or a tampered
mirror would install silently. The checksum pin makes that a loud failure
instead, and it is a different file from `versions.sh` on purpose, since
Renovate bumps versions but cannot compute hashes - a Renovate PR that
bumps a version fails `setup.sh` (and the `assets.bats` test) until
`task tools:checksums` is run on that branch and its output reviewed.
Renovate does this itself: a `postUpgradeTasks` entry in `renovate.json`
reruns `scripts/tools/update_sigstore_lock.bash` (first),
`scripts/tools/update_checksums.bash`,
`scripts/tools/update_npm_lock.bash`,
`scripts/tools/update_openspec_skills.bash`, and
`scripts/tools/sync_versions.bash` on every `versions.sh` bump (the
self-hosted workflow allows exactly those commands, plus the frontend
lint autofix, via `RENOVATE_ALLOWED_COMMANDS`). Hashes computed that way are
trust-on-first-use at bump time, so the PR diff is where a reviewer
cross-checks them.

## How to apply

- A new tool's install block needs the same `[ -x "$BIN_DIR/$tool" ] &&
  version_matches "<extracted version>" "$TOOL_VERSION"` guard as every
  existing one - copy the shape of an existing block, not just an
  existence check (or, for a tool without a version flag, the stamp
  comparison), or a future version bump on that tool will silently no-op.
- After bumping openspec or renovate, run `task tools:npm-lock` and commit the
  lockfile diff (it uses the repo's own npm, never a global one).
- After bumping or adding a directly downloaded pin, run
  `task tools:checksums` first, review the diff (cross-check against the
  upstream project's published checksums where it has any), and commit
  `checksums.txt` with the bump.
- After bumping a pin, actually run `task setup` (not just edit the file)
  and confirm the tool's `--version`/`-version` output changed (for `dir-mcp`,
  confirm `.tools/stamps/dir-mcp` holds the new version).
- After bumping `NODE_VERSION` or `UV_VERSION`, also run
  `task versions:sync` and `task versions:check`. The sync rewrites the
  Dockerfile `ARG` defaults, the image digests, the frontend
  `engines.node` floors, and the docs that state the Node version. See
  [`version-sync`](../quality/version-sync.md).
- None of "update a pin" / "add a tool" / "remove a tool" gets a dedicated
  CI check of the bump procedure itself - they're one-shot maintenance
  actions, not standing invariants, matching the "purely generative,
  one-shot actions" exception
  in
  [`.agents/rules/meta/repo-operation-pipeline.md`](repo-operation-pipeline.md).
  Running `task check:all` after any tooling change is what stands in for
  one: it exercises shellcheck/shfmt and actionlint indirectly, so a
  version bump that shifts their output surfaces immediately.
