# repo-tooling Specification

## Purpose
Defines this repo's own development tooling: a repo-local pinned
toolchain bootstrap, the five-layer script/task/skill/CI/rule pattern
every repo operation follows, the standing checks built on that pattern,
and the CI workflow that runs them all together.

## Requirements

### Requirement: A repo-local toolchain installs without touching the global system
`task setup` (equivalently `./scripts/setup.sh`) SHALL install `task`,
`actionlint`, `shellcheck`, `shfmt`, `bats`, `uv`, `helm`, `node`,
`openspec`, `renovate`, and `dir-mcp` into this repo's own `.tools/`
directory, and SHALL NOT modify the invoking user's global `PATH`, shell
profile, or home directory.

#### Scenario: Fresh clone with no toolchain installed
- **WHEN** `task setup` is run in a clone with no `.tools/` directory
- **THEN** every tool listed above is installed under `.tools/`, and no
  file outside this repo's working tree is modified

### Requirement: Sourcing env.sh exposes the toolchain for the current shell
`source scripts/env.sh` SHALL put `.tools/bin`, `.tools/node/bin`, and
`.tools/bats/bin` on `PATH` for the invoking shell session only, so that
`dir-mcp` is found by `shutil.which("dir-mcp")` and by the shell afterwards.

#### Scenario: dir-mcp is available after setup
- **WHEN** `task setup` has run and `source scripts/env.sh` was sourced
- **THEN** `command -v dir-mcp` prints `.tools/bin/dir-mcp` and that file is
  the release asset for the running OS and architecture, whose SHA-256 matches
  the pin in `scripts/lib/checksums.txt`

### Requirement: Every pinned tool's version is checked for drift, not just presence
`scripts/lib/versions.sh` SHALL be the single place any tool's version is
pinned, including the npm-installed tools; any `package.json` used to
install them SHALL be generated from those pins, never separately
committed. `task setup` SHALL compare each tool's *installed* version against its pin and
reinstall on any mismatch - a tool already present at the wrong version
SHALL NOT be treated as satisfying the pin merely because a binary exists
at its expected path.

#### Scenario: A pin is bumped after the tool is already installed
- **WHEN** a tool's pinned version in `scripts/lib/versions.sh` is
  changed and `task setup` is run again
- **THEN** that tool is reinstalled at the newly pinned version, even
  though a binary from the old version was already present

### Requirement: dir-mcp is reinstalled from its install record
For a tool whose binary cannot report its own version (`dir-mcp`), `task
setup` SHALL compare the version recorded when it was installed, and SHALL
reinstall it when that record is missing or differs from the pin.

#### Scenario: dir-mcp is already installed at the pinned version
- **WHEN** `task setup` is run again and `.tools/bin/dir-mcp` was installed at
  the version now pinned
- **THEN** `dir-mcp` is reported as already installed and nothing is fetched

#### Scenario: dir-mcp has no install record
- **WHEN** `.tools/bin/dir-mcp` exists but its install record is missing or
  names another version
- **THEN** `task setup` reinstalls `dir-mcp` at the pinned version

### Requirement: Every repo operation follows the same five-layer pattern
An operation added to this repo (a check, a validation, a piece of
tooling) SHALL be built as: a script under `scripts/` (or
`scripts/lib/` for a shared helper), a Taskfile task wrapping exactly
that script, a skill under `.agents/skills/` pointing an agent at the
task, CI enforcement running the same task, and a rule under
`.agents/rules/` documenting the convention and cross-linking the other
four layers.

#### Scenario: A new check is added
- **WHEN** a new standing check is added to this repo
- **THEN** it has a script, a Taskfile task wrapping only that script, a
  skill, CI enforcement (via `scripts/checks/check_all.bash`'s parallel list,
  or its own workflow only if its execution model genuinely differs),
  and a rule documenting it - unless it falls under a named exception

### Requirement: Pipeline exceptions are named, not silent gaps
A documented exception SHALL apply when an operation is a judgment-call
convention no script can reliably check, is CI-only orchestration with
no meaningful local invocation, is the bootstrap tooling itself, or is
a purely generative one-shot action with nothing standing left to check
once it runs. Each such exception SHALL be named explicitly, and SHALL
NOT be left as a silent gap.

#### Scenario: An operation matches a documented exception kind
- **WHEN** an operation is a judgment-call convention, CI-only
  orchestration, the bootstrap tooling, or a one-shot generator
- **THEN** it omits the layers that exception covers only when the
  exception is named, and it is not left as a silent gap

### Requirement: Dashes are checked and fixable
`task dashes:check` SHALL scan the repo for an em dash (U+2014) or en
dash (U+2013) and report every hit by file and line, without modifying
any file. `task dashes:fix` SHALL replace every such hit with a plain
ASCII hyphen in place. Both SHALL skip vendored third-party directories
named `third_party`, whose content must stay identical to its upstream
source.

#### Scenario: A dash is present
- **WHEN** `task dashes:check` is run against a repo containing an em
  dash or en dash anywhere in a tracked or untracked, non-ignored file
  outside a `third_party` directory
- **THEN** it reports that file and line, and exits non-zero

#### Scenario: A dash is present in vendored third-party content
- **WHEN** `task dashes:check` or `task dashes:fix` is run and the only
  em dash or en dash is inside a `third_party` directory
- **THEN** the check exits zero and the fix leaves that file unchanged

### Requirement: Shell scripts are linted and format-checked
`task shell:lint` SHALL run `shellcheck` and `shfmt` (pinned to `-i 4
-ci`) against every `.sh`/`.bash` file in the repo and report every
finding without modifying any file. `task shell:fmt` SHALL rewrite every
such file's formatting in place with `shfmt`, without addressing
`shellcheck` findings.

#### Scenario: A script has a shellcheck finding or formatting drift
- **WHEN** `task shell:lint` is run against a repo containing a
  shellcheck finding or a file not matching the pinned `shfmt` style
- **THEN** it reports the finding or diff, and exits non-zero

### Requirement: Workflow files are linted
`task workflows:lint` SHALL run `actionlint` against every file under
`.github/workflows/` and report every finding.

#### Scenario: A workflow file has a schema, syntax, or embedded-shellcheck finding
- **WHEN** `task workflows:lint` is run against a repo containing such a
  finding in any `.github/workflows/*.y*ml` file
- **THEN** it reports the finding and exits non-zero

### Requirement: Workflow file permissions are checked for least privilege
`task workflows:check-permissions` SHALL flag any `.github/workflows/`
file that grants `write-all` (workflow- or job-level) or leaves
permissions completely undeclared.

#### Scenario: A workflow grants write-all or declares no permissions
- **WHEN** `task workflows:check-permissions` is run against a repo
  containing such a file
- **THEN** it reports that file and exits non-zero

### Requirement: Third-party references are checked for immutable pinning
`task pins:check` SHALL flag any `uses:` reference in
`.github/workflows/*.y*ml`, `FROM` instruction in a Dockerfile, or
`image:` field in a compose file that targets a third-party
action/reusable-workflow/image by a mutable tag or branch instead of an
immutable commit SHA or digest, unless that line carries a `#
pin-exempt: <reason>` comment.

#### Scenario: A third-party reference is unpinned
- **WHEN** `task pins:check` is run against a repo containing such a
  reference with no `pin-exempt` comment
- **THEN** it reports that reference by file and line and exits non-zero

### Requirement: Every standing check runs together, in parallel, without failing fast
`task check:all` SHALL run `dashes:check`, `shell:lint`,
`workflows:lint`, `workflows:check-permissions`, `pins:check`, and any
further check added to `scripts/checks/check_all.bash`'s parallel list,
in parallel. It SHALL run every one of them to completion regardless of
any other's outcome, and SHALL end its output with a summary line
reporting pass/fail for each. It SHALL exit non-zero if any of them
failed.

#### Scenario: One check fails, others pass
- **WHEN** `task check:all` is run and exactly one of its checks would
  fail on its own
- **THEN** all of them still run to completion, the summary reports each
  one's own pass/fail, and the overall command exits non-zero

### Requirement: CI runs every check after a single toolchain bootstrap
The `Checks` GitHub Actions workflow (`checks.yaml`) SHALL trigger on
every pull request (regardless of target branch), every push to `main`,
every push of a tag, and manual `workflow_dispatch` - the same event set
as `ci-gate.yaml` (see the `ci-gate` capability's own requirement on
this), so it is always among the sibling runs CI Gate collects. It
SHALL bootstrap the toolchain once (`./scripts/setup.sh`) and then run
`task check:all`, rather than each check bootstrapping its own runner.

#### Scenario: A pull request is opened against any branch
- **WHEN** a pull request is opened or updated, against any branch
- **THEN** the `Checks` workflow runs, bootstrapping the toolchain once
  and then running every check in `task check:all`

### Requirement: Downloaded tool archives are verified against pinned checksums
Every archive `task setup` downloads directly SHALL have its SHA-256
pinned, per exact download URL and for every supported OS and
architecture, in `scripts/lib/checksums.txt`. `task setup` SHALL verify
each download against that pin before unpacking or installing it, and
SHALL fail without installing anything from a download whose checksum
differs, or whose URL has no pinned checksum.

#### Scenario: A downloaded archive has been tampered with
- **WHEN** a tool's archive is served with content whose SHA-256 differs
  from the pinned one
- **THEN** `task setup` fails naming the URL and both digests, and that
  tool is not installed

#### Scenario: A pin is bumped without refreshing checksums
- **WHEN** a version in `scripts/lib/versions.sh` is changed but
  `scripts/lib/checksums.txt` still only pins the old URLs
- **THEN** `task setup` fails for that tool reporting that no checksum is
  pinned, before downloading anything

### Requirement: Checksum pins are regenerable and complete
`task tools:checksums` SHALL regenerate `scripts/lib/checksums.txt` so it
holds exactly one line per distinct download URL, for every directly
downloaded tool on every supported platform, at the currently pinned
versions. A unit test SHALL fail if the file pins any other set of URLs.

#### Scenario: Regenerating after a version bump
- **WHEN** `task tools:checksums` is run after bumping a version
- **THEN** the file holds lines for the new URLs and none for the old
  ones, sorted by URL

### Requirement: npm-installed tools are installed from a committed lockfile
openspec and renovate SHALL be installed from the committed
`scripts/lib/npm-tools/package-lock.json` with a lockfile-exact install
that rejects any drift between `package.json` and the lockfile, and that
does not run package install scripts. `task setup` SHALL reinstall when
the committed lockfile differs from the one last installed, not only when
a tool's own version differs.

#### Scenario: The lockfile changes without a version change
- **WHEN** `package-lock.json` changes a transitive dependency while
  openspec's and renovate's own versions stay the same, and `task setup`
  is run
- **THEN** the npm tools are reinstalled from the new lockfile

#### Scenario: versions.sh and the lockfile disagree
- **WHEN** an npm tool's version in `scripts/lib/versions.sh` differs
  from the one the lockfile was generated for
- **THEN** `task setup` fails instead of resolving a new version, and
  `task tools:npm-lock` regenerates the lockfile

### Requirement: Renovate refreshes content pins with version bumps
When Renovate bumps a pinned version, the same pull request SHALL also
carry the refreshed content pin: `scripts/lib/sigstore/requirements.txt`
regenerated for a `SIGSTORE_VERSION` bump, `scripts/lib/checksums.txt`
regenerated for a `scripts/lib/versions.sh` bump, `package-lock.json`
regenerated for an openspec or renovate bump, and the OpenSpec skill
`generatedBy` stamps regenerated for an openspec bump.

#### Scenario: Renovate bumps shellcheck
- **WHEN** Renovate opens a pull request changing `SHELLCHECK_VERSION`
- **THEN** that pull request also changes the shellcheck lines of
  `scripts/lib/checksums.txt`, and `task setup` succeeds on its branch

#### Scenario: Renovate bumps openspec
- **WHEN** Renovate opens a pull request changing `OPENSPEC_VERSION`
- **THEN** that pull request also updates the npm lockfile and every
  OpenSpec skill `generatedBy` stamp, and `task versions:check` passes
  on its branch

#### Scenario: Renovate bumps SIGSTORE_VERSION
- **WHEN** Renovate opens a pull request changing `SIGSTORE_VERSION`
- **THEN** that pull request also changes `scripts/lib/sigstore/requirements.txt`,
  and `task tools:checksums` succeeds on its branch

### Requirement: Renovate refreshes the Node and uv derived copies
When Renovate bumps `NODE_VERSION` or `UV_VERSION`, the same pull
request SHALL also carry every derived copy of that pin: the Dockerfile
`ARG` defaults, the image digests, the `engines.node` floors, and the
docs.

#### Scenario: Renovate bumps Node
- **WHEN** Renovate opens a pull request changing `NODE_VERSION`
- **THEN** that pull request also updates the Node tarball checksums,
  the UI image `ARG` default and digest, the frontend `engines.node`
  floors, and the docs that state the Node version, and
  `task versions:check` passes on its branch

#### Scenario: Renovate bumps uv
- **WHEN** Renovate opens a pull request changing `UV_VERSION`
- **THEN** that pull request also updates the uv tarball checksums, the
  Python agent image `ARG` default and digest, and
  `task versions:check` passes on its branch

### Requirement: Renovate content refreshes run as post-upgrade tasks
Those refreshes SHALL run via post-upgrade tasks limited to the sigstore
lock generator, the checksum generator, the npm lockfile generator, the
OpenSpec skill generator, and the `versions:sync` generator, with the
sigstore lock first because the checksum generator installs the verifier
from it.

#### Scenario: The sigstore lock is refreshed before checksums
- **WHEN** Renovate opens a pull request changing `SIGSTORE_VERSION`
- **THEN** the post-upgrade tasks regenerate
  `scripts/lib/sigstore/requirements.txt` before regenerating
  `scripts/lib/checksums.txt`

### Requirement: Renovate does not bump generated Node and uv image tags
Renovate's dockerfile manager SHALL stay disabled for the Node and uv
`FROM` lines in the two Dockerfiles, so it does not open its own version
bump from the `ARG` default.

#### Scenario: Renovate sees the ARG default
- **WHEN** Renovate scans `docker/Dockerfile.ui` or the `astral/uv` line
  of `docker/Dockerfile.python-agent`
- **THEN** it opens no pull request for the Node or uv version, because
  the dockerfile manager is disabled for those lines

### Requirement: Renovate proposes only plain dir-mcp releases
A Renovate bump of `DIR_MCP_VERSION` SHALL propose only plain
`<major>.<minor>.<patch>` releases and SHALL NOT propose a release with a
`-mcp.<build>` suffix, because the generated digest record and the image
copies read only a plain version.

#### Scenario: A newer plain release of dir-mcp is published
- **WHEN** `agntcy/dir-mcp` publishes `v1.4.0` while `DIR_MCP_VERSION` is
  `1.3.9`
- **THEN** Renovate proposes `1.4.0` for `DIR_MCP_VERSION`

#### Scenario: A release with a build suffix is published
- **WHEN** `agntcy/dir-mcp` publishes `v1.4.0-mcp.1`
- **THEN** Renovate does not propose it for `DIR_MCP_VERSION`

#### Scenario: The older plain release of the pinned version exists
- **WHEN** `DIR_MCP_VERSION` is `1.3.9` and `v1.3.8` exists
- **THEN** Renovate does not propose `1.3.8`

### Requirement: Dockerfile version defaults are generated from versions.sh
`docker/Dockerfile.ui` SHALL declare `ARG NODE_VERSION=<NODE_VERSION>` and
`docker/Dockerfile.python-agent` SHALL declare `ARG UV_VERSION=<UV_VERSION>`,
each before the first `FROM` and each with the value from
`scripts/lib/versions.sh`. A comment on the line above each `ARG` SHALL say
`# managed by task versions:sync`. A human SHALL edit only
`scripts/lib/versions.sh`. The default is a derived copy, like the image
digest.

#### Scenario: An image is built without any setup
- **WHEN** a developer who has not sourced `scripts/env.sh` runs
  `docker compose build` or `docker build` for the UI image or a Python
  agent image
- **THEN** the build uses the pinned version from the Dockerfile default
  and does not fail for a missing variable

#### Scenario: A default disagrees with the pin
- **WHEN** an `ARG` default in either Dockerfile is not the matching
  value in `scripts/lib/versions.sh`
- **THEN** `task versions:check` fails and names the Dockerfile

### Requirement: Compose files and workflows do not pass Node or uv build args
No compose file and no workflow SHALL pass a `NODE_VERSION` or
`UV_VERSION` build arg.

#### Scenario: A compose service passes the build arg
- **WHEN** a compose build block passes `NODE_VERSION` or `UV_VERSION`
- **THEN** `task versions:check` fails and names the `build:` line,
  because the value would be a second copy

### Requirement: One generator syncs every derived copy of the Node and uv pins
`task versions:sync` SHALL rewrite every copy of `NODE_VERSION` and
`UV_VERSION` that cannot read `scripts/lib/versions.sh`: the `ARG`
defaults, the digest records and the `@sha256:` pins in the two
Dockerfiles, the frontend `engines.node` floors, and the Node sentences in
the docs. It SHALL change nothing and exit zero when every copy already
matches.

#### Scenario: The pin is bumped
- **WHEN** `NODE_VERSION` or `UV_VERSION` changes and `task versions:sync`
  runs
- **THEN** every derived copy of that pin matches the new version

### Requirement: versions:sync check mode reports stale Node and uv copies
`task versions:sync` SHALL have a check mode that reports every copy of
`NODE_VERSION` or `UV_VERSION` that differs from the pin and exits
non-zero, without writing any file and without network access. The check
mode SHALL treat a digest record for a different version than the pin as
a difference.

#### Scenario: Check mode finds a stale copy
- **WHEN** a pin is bumped and `task versions:sync` is not run, and check
  mode runs
- **THEN** it exits non-zero, names each stale file, and tells the reader
  to run `task versions:sync`, and no file changed

#### Scenario: Check mode runs offline
- **WHEN** check mode runs with no network access
- **THEN** it gives the same answer as with network access

### Requirement: Node installs use NODE_VERSION
Every install of Node.js in this repo SHALL take its version from
`NODE_VERSION` in `scripts/lib/versions.sh`. An install SHALL NOT carry
a second copy of that version, except a derived copy that
`task versions:sync` writes and `task versions:check` verifies. This
covers the local toolchain install, frontend CI, and the UI image
(`docker/Dockerfile.ui` and every build that uses it).

#### Scenario: Frontend CI sets up Node
- **WHEN** the frontend CI workflow sets up Node
- **THEN** the version it passes is `NODE_VERSION` read from
  `scripts/lib/versions.sh` during the job, and the workflow file does
  not contain a Node version literal

#### Scenario: The UI image is built
- **WHEN** the UI image is built locally or in CI
- **THEN** the Node base image tag is the `NODE_VERSION` default in
  `docker/Dockerfile.ui`, which equals the pin, and the build needs no
  build argument

#### Scenario: A new Node install names a different version
- **WHEN** a Dockerfile or workflow installs Node at a version other
  than `NODE_VERSION`
- **THEN** the standing Node version check fails and names that file

### Requirement: An image or workflow without Node does not gain a Node install
An image or workflow that does not install Node SHALL stay that way. If
one of those later gains a Node install, that install SHALL use
`NODE_VERSION` too.

#### Scenario: A Python agent image does not install Node
- **WHEN** `docker/Dockerfile.python-agent` is built
- **THEN** the image still has no Node install, and the build is not
  required to receive `NODE_VERSION`

### Requirement: Node consumers that cannot read the variable match NODE_VERSION
A frontend `package.json` `engines.node` value, the committed UI base
image digest, and each doc that states which Node version to install
SHALL match `NODE_VERSION`. `engines.node` SHALL be `>=` followed by
`NODE_VERSION`. The committed digest SHALL be the digest of the
`node:<NODE_VERSION>-alpine` manifest list, and the UI Dockerfile SHALL
pin that digest.

#### Scenario: The engine floor matches the pin
- **WHEN** the Node version check runs and both frontend `package.json`
  files set `engines.node` to `>=` plus the current `NODE_VERSION`
- **THEN** that part of the check passes

#### Scenario: The engine floor is a different version
- **WHEN** either frontend `package.json` sets `engines.node` to a floor
  other than the current `NODE_VERSION`
- **THEN** the check fails and names that file

#### Scenario: The image digest is for a different Node version
- **WHEN** `NODE_VERSION` changes and the committed UI image digest is
  still the digest recorded for the previous version
- **THEN** the check fails, and a UI image build that used the stale
  digest is not treated as satisfying the new pin

#### Scenario: A doc states a different Node version
- **WHEN** `TUTORIAL.md`, either app README, or either frontend README
  states a Node version other than `NODE_VERSION`
- **THEN** the check fails and names that file

### Requirement: One standing check enforces the Node pin
`task versions:check` SHALL read `NODE_VERSION` and enforce the Node
install requirement and the Node consumer requirement. It SHALL be one
script, with one function for Node.
It SHALL run as part of `task check:all`.

#### Scenario: Node agrees everywhere it is installed
- **WHEN** `task versions:check` runs and every Node install reads
  `NODE_VERSION`, and every literal consumer matches it
- **THEN** the command exits zero

### Requirement: The Python agent image uses UV_VERSION
`docker/Dockerfile.python-agent` SHALL take its uv base image tag from
`UV_VERSION`, declared as `ARG UV_VERSION=<UV_VERSION>` before the first
`FROM`, where the default is the value in `scripts/lib/versions.sh`. The
image SHALL pin the digest of
`astral/uv:<UV_VERSION>-python3.13-trixie-slim`. The `python3.13` and
`trixie-slim` parts of the tag SHALL stay literals.

#### Scenario: The Python agent image is built
- **WHEN** a Python agent image is built locally or in CI
- **THEN** the uv tag is the `UV_VERSION` default in the Dockerfile,
  which equals the pin, and the build needs no build argument

#### Scenario: The uv digest is for a different version
- **WHEN** `UV_VERSION` changes and the committed uv image digest is
  still the digest recorded for the previous version
- **THEN** the standing version check fails, and a build that used the
  stale digest is not treated as satisfying the new pin

### Requirement: Helm CI uses HELM_VERSION
The workflow that packages Helm charts SHALL install Helm from
`HELM_VERSION` in `scripts/lib/versions.sh`. That workflow file SHALL
NOT contain a Helm version literal.

#### Scenario: Helm CI installs Helm
- **WHEN** the Helm package workflow sets up Helm
- **THEN** the version it passes is read from `HELM_VERSION` during the
  job, and the workflow file does not contain a Helm version literal

#### Scenario: Another action in that workflow has a version input
- **WHEN** a step other than `azure/setup-helm` in the Helm package
  workflow sets a numeric `version:` input
- **THEN** the Helm part of the version check does not fail on it

### Requirement: CI installs the uv CLI at UV_VERSION
Every workflow step that uses `astral-sh/setup-uv` SHALL pass
`UV_VERSION` from `scripts/lib/versions.sh` as its `version:` input. The
workflow SHALL export `UV_VERSION` from that file before the step runs.
A step with no `version:` input or a literal one SHALL fail the check.

#### Scenario: A workflow sets up uv
- **WHEN** a workflow uses `astral-sh/setup-uv`
- **THEN** its `version:` input reads `UV_VERSION` from the job env,
  which the workflow exported from `scripts/lib/versions.sh`

#### Scenario: A workflow sets up uv without a version
- **WHEN** a `setup-uv` step has no `version:` input or a numeric one
- **THEN** the standing version check fails

### Requirement: npm tool pins and OpenSpec skill stamps match versions.sh
The committed npm tools lockfile SHALL record openspec at
`OPENSPEC_VERSION` and renovate at `RENOVATE_VERSION`. Each generated
OpenSpec skill stamp SHALL equal `OPENSPEC_VERSION`.

#### Scenario: The lockfile matches the npm pins
- **WHEN** the version check runs and the lockfile's openspec and
  renovate versions equal `OPENSPEC_VERSION` and `RENOVATE_VERSION`
- **THEN** that part of the check passes

#### Scenario: A skill stamp disagrees
- **WHEN** a generated OpenSpec skill stamp is not `OPENSPEC_VERSION`
- **THEN** the version check fails and names that file

### Requirement: Tools with no second install stay single-sourced
actionlint, bats, shellcheck, shfmt, and task SHALL be installed only
by the local toolchain, which SHALL read the matching variable in
`scripts/lib/versions.sh`. A workflow or Dockerfile that installs one
of them anywhere else, at any version or none, SHALL fail the version
check. A workflow that uses an action which installs one of them SHALL
fail the check, whatever the action's tag.

#### Scenario: A workflow installs one of those tools elsewhere
- **WHEN** a workflow or Dockerfile installs actionlint, bats,
  shellcheck, shfmt, or task with a package manager, an installer
  script, or a release download, with or without a version
- **THEN** the version check fails and names that file

#### Scenario: A comment mentions an install
- **WHEN** a workflow or Dockerfile comment line mentions installing one
  of those tools and no other line installs it
- **THEN** that part of the check passes

#### Scenario: A workflow uses an action for one of those tools
- **WHEN** a workflow has a `uses:` line for an action that installs
  actionlint, bats, shellcheck, shfmt, or task
- **THEN** the version check fails and names that file and the tool,
  whatever the action's version tag

### Requirement: The version check reads active lines and whole steps
`task versions:check` SHALL ignore full-line comments and SHALL read an
action's version input from the whole step that uses it. A comment SHALL
NOT satisfy or trigger a check.

#### Scenario: A comment mentions the export
- **WHEN** a workflow contains a pin assignment only inside comment lines
- **THEN** the version check does not treat that comment as the
  assignment

#### Scenario: A setup-helm step is written as an inline mapping
- **WHEN** a workflow has a step written as one flow mapping that uses
  `azure/setup-helm` and sets `version` to `4.3.0`
- **THEN** the version check fails and names that file

### Requirement: setup-node and setup-helm pass the pin expression
An `actions/setup-node` or `azure/setup-helm` step whose version input
is missing, is a literal, or is any expression other than
`${{ env.<PIN> }}` or `${{ steps.<id>.outputs.<name> }}` SHALL fail the
version check, in any workflow and in any YAML form.

#### Scenario: A setup-node step passes a literal version
- **WHEN** a workflow step uses `actions/setup-node` and sets `version`
  to a literal
- **THEN** the version check fails and names that file

### Requirement: The version check rejects a Node or uv compose build arg
`task versions:check` SHALL check each compose build block on its own. A
compose build block that passes `NODE_VERSION` or `UV_VERSION`, in any
form or with any value, SHALL fail the version check.

#### Scenario: A compose service passes a version build arg
- **WHEN** a service in a compose file lists `NODE_VERSION` or
  `UV_VERSION` under `build:` args, as a map entry or a list item
- **THEN** the version check fails and names the service's `build:` line

#### Scenario: One compose service leaves out the build arg
- **WHEN** one service in a compose file builds
  `docker/Dockerfile.python-agent` and passes no `UV_VERSION` build arg,
  while no other service passes it either
- **THEN** the version check does not fail, because the Dockerfile default
  supplies the version

### Requirement: An OpenSpec skill without a generatedBy stamp fails the check
An OpenSpec skill with no `generatedBy` stamp SHALL fail the version
check.

#### Scenario: An OpenSpec skill has no stamp
- **WHEN** a generated OpenSpec skill file has no `generatedBy` stamp
- **THEN** the version check fails and names that file

### Requirement: Digest generators refuse single-platform manifests
`scripts/tools/sync_versions.bash` SHALL record a digest only when the
final registry response has a manifest-list or OCI index content type,
and SHALL otherwise fail without changing any file.

#### Scenario: The registry returns a single-platform manifest
- **WHEN** the manifest response has a single-platform content type
- **THEN** the script exits non-zero and leaves the digest records,
  `ARG` defaults and Dockerfiles unchanged

### Requirement: versions:check covers every pin
`task versions:check` SHALL enforce the requirements in this change and
the Node pin requirements. It SHALL run as part of `task check:all`.

#### Scenario: Every pin agrees
- **WHEN** `task versions:check` runs and every install reads its pin,
  every derived copy matches that pin, and the generator's check mode
  finds no difference
- **THEN** the command exits zero

### Requirement: Checksum pins for dir-mcp come only from signature-verified assets
`task tools:checksums` SHALL verify each `dir-mcp` release asset against
its published sigstore bundle before recording the asset's SHA-256 in
`scripts/lib/checksums.txt`. The expected signer SHALL be the `dir-mcp`
repository's release workflow at the tag matching the pinned version,
issued by GitHub Actions. If verification fails for any platform, the
task SHALL exit non-zero and SHALL NOT write any checksum line for
`dir-mcp`.

#### Scenario: Genuine release asset
- **WHEN** `task tools:checksums` runs and every `dir-mcp` asset matches its
  bundle and expected signer
- **THEN** the four `dir-mcp` checksum lines are written

#### Scenario: Asset altered after signing
- **WHEN** an asset's bytes do not match its bundle's digest
- **THEN** the task fails naming the asset and writes no `dir-mcp` line

#### Scenario: Bundle signed by another identity
- **WHEN** a bundle verifies but its signer is not the expected release
  workflow at the pinned tag
- **THEN** the task fails and writes no `dir-mcp` line

### Requirement: task setup verifies dir-mcp by the pinned checksum only
`task setup` SHALL keep verifying a `dir-mcp` download only against the
pinned SHA-256, and SHALL NOT need network access beyond the download
itself.

#### Scenario: Setup verifies the pinned digest only
- **WHEN** `task setup` installs `dir-mcp`
- **THEN** it checks the download against the pinned SHA-256 and makes no
  network request beyond the download itself

### Requirement: The dir-mcp verifier is installed from a hashed lock
The verifier itself SHALL be installed only from a committed requirements
file that pins `sigstore` and every transitive package by SHA-256, with
hash checking enforced, and `task tools:checksums` SHALL refuse to run
when that file's `sigstore` version differs from the pin in
`scripts/lib/versions.sh`.

#### Scenario: A verifier package does not match its pinned hash
- **WHEN** any package in the verifier's requirements file does not match its
  pinned SHA-256 at install time
- **THEN** the task fails before verifying anything and writes no `dir-mcp`
  line

#### Scenario: The verifier pin and its requirements file disagree
- **WHEN** `SIGSTORE_VERSION` is bumped without regenerating the requirements
  file
- **THEN** `task tools:checksums` fails naming `task tools:sigstore-lock`

### Requirement: The dir-mcp image copies are generated from versions.sh
Every copy of the dir-mcp image tag SHALL be derived from `DIR_MCP_VERSION`
in `scripts/lib/versions.sh`, which a human edits. The copies are the
`ARG DIR_MCP_VERSION` default and the dir-mcp `FROM` line in
`docker/Dockerfile.python-agent`, and the `dir-mcp-server` `image:` line in
the lungo and recruiter compose files. Each carries a
`# managed by task versions:sync` comment on the line above it.

#### Scenario: The Dockerfile reads the default
- **WHEN** `docker/Dockerfile.python-agent` is read
- **THEN** `ARG DIR_MCP_VERSION` is declared before the first `FROM`, and the
  dir-mcp `FROM` uses `${DIR_MCP_VERSION}` as its tag

#### Scenario: A compose file pins the image
- **WHEN** a compose file is read
- **THEN** the `dir-mcp-server` `image:` line is the literal
  `ghcr.io/agntcy/dir-mcp:<DIR_MCP_VERSION>@sha256:<digest>`, and no compose
  file or workflow passes a `DIR_MCP_VERSION` build arg

#### Scenario: The pin is bumped
- **WHEN** `DIR_MCP_VERSION` changes and `task versions:sync` runs
- **THEN** the Dockerfile `ARG` default and both compose `image:` lines name
  the new version

#### Scenario: A compose service is started without setup
- **WHEN** a developer who has not sourced `scripts/env.sh` runs
  `docker compose up` for a service that uses the dir-mcp image
- **THEN** the image is the pinned tag and digest from the compose file, and
  the run does not fail for a missing variable

#### Scenario: A copy disagrees with the pin
- **WHEN** a Dockerfile default or a compose `image:` line is not the value
  derived from the pin
- **THEN** `task versions:check` fails and names the file

### Requirement: The dir-mcp image digest is recorded for the pinned version
The digest in the Dockerfile `FROM` line and in each compose `image:` line
SHALL be the index digest of `ghcr.io/agntcy/dir-mcp:<DIR_MCP_VERSION>`, and
`scripts/lib/dir-mcp-image.txt` SHALL record that version and digest.

#### Scenario: The digest record is for a different version
- **WHEN** `DIR_MCP_VERSION` changes and the committed record still names the
  previous version
- **THEN** the standing version check fails, and the stale digest is not
  treated as satisfying the new pin

### Requirement: The docs do not state the dir-mcp image tag
No Markdown document SHALL name `ghcr.io/agntcy/dir-mcp:` followed by a
version, so that a doc is never a second copy of the pin. `CHANGELOG.md`,
which records released tags, and the OpenSpec documents are exempt.

#### Scenario: A doc states the image tag
- **WHEN** a doc other than the exempt ones names `ghcr.io/agntcy/dir-mcp:`
  followed by a version
- **THEN** `task versions:check` fails and names the doc

#### Scenario: The changelog records a released tag
- **WHEN** `CHANGELOG.md` names a released dir-mcp image tag
- **THEN** `task versions:check` does not fail for it

### Requirement: One generator syncs the dir-mcp image pins with the Node and uv pins
`task versions:sync` SHALL rewrite the dir-mcp image pins named in the
previous requirement in the same run as the Node and uv copies. It SHALL
change nothing and exit zero when every copy already matches. Its check mode
SHALL report every dir-mcp copy that differs from the pin and exit non-zero,
without writing a file and without network access, and SHALL treat a digest
record for a different version than the pin as a difference.

#### Scenario: Sync runs with nothing to change
- **WHEN** every dir-mcp copy already matches the pin and the sync runs
- **THEN** no file changes and no network request is made

#### Scenario: Check mode finds a stale compose file
- **WHEN** `DIR_MCP_VERSION` is bumped and the sync is not run, and check
  mode runs
- **THEN** it exits non-zero, names each stale file, tells the reader to run
  `task versions:sync`, and no file changed

### Requirement: The dir-mcp digest comes from ghcr.io only when needed
`scripts/tools/sync_versions.bash` SHALL look up the dir-mcp index digest on
ghcr.io only when `scripts/lib/dir-mcp-image.txt` is missing or names another
version than the pin, and SHALL record it only from a manifest-list or OCI
index response.

#### Scenario: Sync runs after a bump
- **WHEN** `DIR_MCP_VERSION` changes and `task versions:sync` runs with
  network access
- **THEN** it fetches the index digest from ghcr.io once, writes the record,
  and rewrites the Dockerfile and both compose files

#### Scenario: ghcr.io returns a single-platform manifest
- **WHEN** the manifest response for the dir-mcp tag has a single-platform
  content type
- **THEN** the generator exits non-zero and leaves the record, the Dockerfile
  and the compose files unchanged

### Requirement: Renovate leaves the dir-mcp image pins to the generator
When Renovate bumps `DIR_MCP_VERSION`, the same pull request SHALL carry the
refreshed dir-mcp image pins, produced by the `versions:sync` post-upgrade
task, whose file filters SHALL include `scripts/lib/dir-mcp-image.txt` and
both compose files. Renovate's dockerfile and docker-compose managers SHALL
stay disabled for the dir-mcp image, so that they never open a bump for a
generated copy.

#### Scenario: Renovate bumps dir-mcp
- **WHEN** Renovate opens a pull request changing `DIR_MCP_VERSION`
- **THEN** that pull request also updates the dir-mcp checksums, the
  Dockerfile `ARG` default and digest, both compose `image:` lines and the
  digest record, and `task versions:check` passes on its branch

#### Scenario: Renovate sees a generated dir-mcp copy
- **WHEN** Renovate scans the Dockerfile `FROM` line or a compose `image:`
  line for dir-mcp
- **THEN** it opens no pull request for the dir-mcp image, because the
  dockerfile and docker-compose managers are disabled for it

### Requirement: The generator refuses a dir-mcp pin it cannot read back
`task versions:sync`, in write and check mode, SHALL fail before it writes
any file when `DIR_MCP_VERSION` is not a plain
`<major>.<minor>.<patch>` version, and the error SHALL name the pin and say
that a `-mcp.<build>` suffix is not supported.

#### Scenario: The pin carries a build suffix
- **WHEN** `DIR_MCP_VERSION` is `1.4.0-mcp.1` and `task versions:sync` runs
- **THEN** it exits non-zero, names `DIR_MCP_VERSION`, and no file changes,
  including the Node and uv copies

#### Scenario: Check mode sees the same pin
- **WHEN** `DIR_MCP_VERSION` is `1.4.0-mcp.1` and check mode runs
- **THEN** it exits non-zero with the same error and no file changes

### Requirement: A literal dir-mcp pin outside versions.sh fails the check
`task versions:check` SHALL fail when a Dockerfile, workflow or script other
than `scripts/lib/versions.sh` assigns `DIR_MCP_VERSION` a literal version,
except the generated `ARG DIR_MCP_VERSION=<pin>` default that has the
`# managed by task versions:sync` comment directly above it.

#### Scenario: Another Dockerfile assigns the pin
- **WHEN** a Dockerfile other than `docker/Dockerfile.python-agent` contains
  `ARG DIR_MCP_VERSION=1.3.9`
- **THEN** `task versions:check` fails and names that file

#### Scenario: The generated default is present
- **WHEN** `docker/Dockerfile.python-agent` has the generated default under
  its marker comment
- **THEN** `task versions:check` does not fail for it
