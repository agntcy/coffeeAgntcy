#!/usr/bin/env bash
# Bootstraps this repo's toolchain into .tools/, entirely local to the
# repo: never touches the user's global PATH, shell profile, or home
# directory.
#
# Deliberately a plain script, not a Taskfile task: `task` itself may not
# exist yet on a fresh clone, so bootstrapping it *through* the Taskfile
# would be circular. Local devs run:
#   ./scripts/setup.sh
#   source scripts/env.sh   # put .tools/bin, .tools/node/bin, and .tools/bats/bin on PATH for this shell session
#
# The full setup also installs dir-mcp (the Directory MCP server) into
# .tools/bin, with a version stamp in .tools/stamps.
#
# Tools install in dependency order (node before the npm-installed
# openspec and renovate), not alphabetically; the pins in
# scripts/lib/versions.sh are the alphabetical list.
#
# CI (see checks.yaml and ci-gate.yaml) passes --lint-only: neither
# required workflow runs openspec, renovate or dir-mcp, so CI skips the
# node/openspec/renovate/dir-mcp install and only bootstraps the lint binaries
# (task, actionlint, shellcheck, shfmt) plus bats (needed by the bash test
# suite, which does run under --lint-only), uv (needed by the uv.lock
# sync check) and helm (needed by the Chart.lock sync check).
#
# Refuses bash older than 4.4 before installing anything. Repo scripts
# need that version: an empty "${array[@]}" under set -u, and mapfile -d.
# macOS /bin/bash is 3.2.
set -euo pipefail

# SETUP_BASH_MAJOR, when set, stands in for this interpreter's major
# version (tests). SETUP_BASH_MINOR is the minor version and defaults to
# 0. A normal run leaves both unset.
if [[ -n "${SETUP_BASH_MAJOR:-}" ]]; then
    bash_major="$SETUP_BASH_MAJOR"
    bash_minor="${SETUP_BASH_MINOR:-0}"
    bash_reported="${bash_major}.${bash_minor}"
else
    bash_major="${BASH_VERSINFO[0]}"
    bash_minor="${BASH_VERSINFO[1]}"
    bash_reported="$BASH_VERSION"
fi
if ((bash_major < 4 || (bash_major == 4 && bash_minor < 4))); then
    echo "error: bash 4.4 or newer is required (this is ${bash_reported})" >&2
    echo "On macOS, /bin/bash is 3.2. Install a current bash (brew install bash) and put it before /bin on PATH." >&2
    exit 1
fi
unset bash_major bash_minor bash_reported

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
BIN_DIR="$REPO_ROOT/.tools/bin"
NODE_DIR="$REPO_ROOT/.tools/node"
BATS_DIR="$REPO_ROOT/.tools/bats"
STAMPS_DIR="$REPO_ROOT/.tools/stamps"

LINT_ONLY=0
if [[ "${1:-}" == "--lint-only" ]]; then
    LINT_ONLY=1
fi

# shellcheck source=scripts/lib/versions.sh
source "$SCRIPT_DIR/lib/versions.sh"
# shellcheck source=scripts/lib/fetch.sh
source "$SCRIPT_DIR/lib/fetch.sh"
# shellcheck source=scripts/lib/assets.sh
source "$SCRIPT_DIR/lib/assets.sh"
# shellcheck source=scripts/lib/npm_tools.sh
source "$SCRIPT_DIR/lib/npm_tools.sh"
# shellcheck source=scripts/lib/platform.sh
source "$SCRIPT_DIR/lib/platform.sh"

# setup.sh's own job is to fetch installers, so it needs a fetcher itself;
# ensure_fetcher (scripts/lib/fetch.sh) installs curl via a detected package
# manager if neither curl nor wget is already present, or fails with
# instructions if it can't.
ensure_fetcher

mkdir -p "$BIN_DIR"

# Compares two version strings, ignoring a leading 'v' on either side (some
# tools print one, some don't, and the pins in lib/versions.sh aren't
# consistent either) - so bumping a pin there is what actually decides
# whether a tool gets reinstalled below, not just whether a binary happens
# to already exist.
version_matches() {
    [ "${1#v}" = "${2#v}" ]
}

NPM_TOOLS_SRC="$SCRIPT_DIR/lib/npm-tools"
NPM_TOOLS_DIR="$REPO_ROOT/.tools/npm"

OS="$(detect_os)"
ARCH_GNU="$(detect_arch_gnu)"

if [ -x "$BIN_DIR/task" ] && version_matches "$("$BIN_DIR/task" --version)" "$TASK_VERSION"; then
    echo "task: already installed ($("$BIN_DIR/task" --version))"
else
    echo "task: installing $TASK_VERSION into $BIN_DIR ..."
    TMP_DIR="$(mktemp -d)"
    FETCH_VERIFIED "$(asset_url task "$OS" "$ARCH_GNU")" >"$TMP_DIR/task.tar.gz"
    tar -xzf "$TMP_DIR/task.tar.gz" -C "$TMP_DIR" task
    install "$TMP_DIR/task" "$BIN_DIR/task"
    rm -rf "$TMP_DIR"
    echo "task: installed ($("$BIN_DIR/task" --version))"
fi

if [ -x "$BIN_DIR/actionlint" ] && version_matches "$("$BIN_DIR/actionlint" -version | head -n 1)" "$ACTIONLINT_VERSION"; then
    echo "actionlint: already installed ($("$BIN_DIR/actionlint" -version | head -n 1))"
else
    echo "actionlint: installing $ACTIONLINT_VERSION into $BIN_DIR ..."
    TMP_DIR="$(mktemp -d)"
    FETCH_VERIFIED "$(asset_url actionlint "$OS" "$ARCH_GNU")" >"$TMP_DIR/actionlint.tar.gz"
    tar -xzf "$TMP_DIR/actionlint.tar.gz" -C "$TMP_DIR" actionlint
    install "$TMP_DIR/actionlint" "$BIN_DIR/actionlint"
    rm -rf "$TMP_DIR"
    echo "actionlint: installed ($("$BIN_DIR/actionlint" -version | head -n 1))"
fi

if [ -x "$BIN_DIR/shellcheck" ] && version_matches "$("$BIN_DIR/shellcheck" --version | awk -F': ' '/^version:/{print $2}')" "$SHELLCHECK_VERSION"; then
    echo "shellcheck: already installed ($("$BIN_DIR/shellcheck" --version | grep '^version:'))"
else
    echo "shellcheck: installing $SHELLCHECK_VERSION into $BIN_DIR ..."
    TMP_DIR="$(mktemp -d)"
    FETCH_VERIFIED "$(asset_url shellcheck "$OS" "$ARCH_GNU")" >"$TMP_DIR/shellcheck.tar.gz"
    tar -xzf "$TMP_DIR/shellcheck.tar.gz" -C "$TMP_DIR"
    install "$TMP_DIR/shellcheck-v${SHELLCHECK_VERSION}/shellcheck" "$BIN_DIR/shellcheck"
    rm -rf "$TMP_DIR"
    echo "shellcheck: installed ($("$BIN_DIR/shellcheck" --version | grep '^version:'))"
fi

if [ -x "$BIN_DIR/shfmt" ] && version_matches "$("$BIN_DIR/shfmt" --version)" "$SHFMT_VERSION"; then
    echo "shfmt: already installed ($("$BIN_DIR/shfmt" --version))"
else
    echo "shfmt: installing $SHFMT_VERSION into $BIN_DIR ..."
    TMP_DIR="$(mktemp -d)"
    FETCH_VERIFIED "$(asset_url shfmt "$OS" "$ARCH_GNU")" >"$TMP_DIR/shfmt"
    install "$TMP_DIR/shfmt" "$BIN_DIR/shfmt"
    rm -rf "$TMP_DIR"
    echo "shfmt: installed ($("$BIN_DIR/shfmt" --version))"
fi

# dir-mcp (the Directory MCP server) ships as a single raw binary, like shfmt.
# Installed only by the full setup, not under --lint-only: the lint-only CI
# bootstrap never runs it. It is a stdio MCP server with no --version output,
# so there is nothing to compare against the pin; a stamp file
# (.tools/stamps/dir-mcp, holding the installed version) stands in for
# version_matches. The stamp is written only after a successful install, so
# a failed fetch never leaves one behind.
if [ "$LINT_ONLY" -eq 0 ]; then
    if [ -x "$BIN_DIR/dir-mcp" ] && [ "$(cat "$STAMPS_DIR/dir-mcp" 2>/dev/null || true)" = "$DIR_MCP_VERSION" ]; then
        echo "dir-mcp: already installed ($DIR_MCP_VERSION)"
    else
        echo "dir-mcp: installing $DIR_MCP_VERSION into $BIN_DIR ..."
        TMP_DIR="$(mktemp -d)"
        FETCH_VERIFIED "$(asset_url dir-mcp "$OS" "$ARCH_GNU")" >"$TMP_DIR/dir-mcp"
        install "$TMP_DIR/dir-mcp" "$BIN_DIR/dir-mcp"
        rm -rf "$TMP_DIR"
        mkdir -p "$STAMPS_DIR"
        printf '%s\n' "$DIR_MCP_VERSION" >"$STAMPS_DIR/dir-mcp"
        echo "dir-mcp: installed ($DIR_MCP_VERSION)"
    fi
else
    echo "dir-mcp: skipped (--lint-only)"
fi

# dirctl, kind, kubectl and helmfile run the kind cluster tests of the Helm charts
# (see .agents/skills/repo-tooling/testing-charts-on-kind/SKILL.md), which no
# lint-only CI job needs, so only the full setup installs them. dirctl (it
# publishes the records of the Directory), kind and kubectl are single raw
# binaries, helmfile is a tar.gz with the binary at
# its root. Their version output differs per tool and release, so, like
# dir-mcp, a stamp (.tools/stamps/<tool>, written only after a successful
# install) records the installed version instead of comparing output.
if [ "$LINT_ONLY" -eq 0 ]; then
    for cluster_tool in dirctl helmfile kind kubectl; do
        case "$cluster_tool" in
            dirctl) cluster_tool_version="$DIRCTL_VERSION" ;;
            helmfile) cluster_tool_version="$HELMFILE_VERSION" ;;
            kind) cluster_tool_version="$KIND_VERSION" ;;
            kubectl) cluster_tool_version="$KUBECTL_VERSION" ;;
        esac
        if [ -x "$BIN_DIR/$cluster_tool" ] && [ "$(cat "$STAMPS_DIR/$cluster_tool" 2>/dev/null || true)" = "$cluster_tool_version" ]; then
            echo "$cluster_tool: already installed ($cluster_tool_version)"
        else
            echo "$cluster_tool: installing $cluster_tool_version into $BIN_DIR ..."
            TMP_DIR="$(mktemp -d)"
            if [ "$cluster_tool" = "helmfile" ]; then
                FETCH_VERIFIED "$(asset_url helmfile "$OS" "$ARCH_GNU")" >"$TMP_DIR/helmfile.tar.gz"
                tar -xzf "$TMP_DIR/helmfile.tar.gz" -C "$TMP_DIR" helmfile
            else
                FETCH_VERIFIED "$(asset_url "$cluster_tool" "$OS" "$ARCH_GNU")" >"$TMP_DIR/$cluster_tool"
            fi
            install "$TMP_DIR/$cluster_tool" "$BIN_DIR/$cluster_tool"
            rm -rf "$TMP_DIR"
            mkdir -p "$STAMPS_DIR"
            printf '%s\n' "$cluster_tool_version" >"$STAMPS_DIR/$cluster_tool"
            echo "$cluster_tool: installed ($cluster_tool_version)"
        fi
    done
else
    echo "dirctl/helmfile/kind/kubectl: skipped (--lint-only)"
fi

# uv ships as a tar.gz holding uv-<triple>/uv (plus uvx). Installed
# unconditionally (not gated behind --lint-only): `uv lock --check`, run by
# check_uv_locks.bash, is one of the standing checks in check_all.bash.
if [ -x "$BIN_DIR/uv" ] && version_matches "$("$BIN_DIR/uv" --version | awk '{print $2}')" "$UV_VERSION"; then
    echo "uv: already installed ($("$BIN_DIR/uv" --version))"
else
    echo "uv: installing $UV_VERSION into $BIN_DIR ..."
    TRIPLE_UV="$(detect_triple_uv)"
    TMP_DIR="$(mktemp -d)"
    FETCH_VERIFIED "$(asset_url uv "$OS" "$ARCH_GNU")" >"$TMP_DIR/uv.tar.gz"
    tar -xzf "$TMP_DIR/uv.tar.gz" -C "$TMP_DIR"
    install "$TMP_DIR/uv-${TRIPLE_UV}/uv" "$BIN_DIR/uv"
    rm -rf "$TMP_DIR"
    echo "uv: installed ($("$BIN_DIR/uv" --version))"
fi

# helm ships as a tar.gz holding <os>-<arch>/helm. Installed unconditionally
# (not gated behind --lint-only): `helm dependency update`, run by
# update_chart_locks.bash, is what the Helm chart lock check in
# check_all.bash re-runs to detect a stale Chart.lock.
if [ -x "$BIN_DIR/helm" ] && version_matches "$("$BIN_DIR/helm" version --template '{{.Version}}')" "$HELM_VERSION"; then
    echo "helm: already installed ($("$BIN_DIR/helm" version --template '{{.Version}}'))"
else
    echo "helm: installing $HELM_VERSION into $BIN_DIR ..."
    TMP_DIR="$(mktemp -d)"
    FETCH_VERIFIED "$(asset_url helm "$OS" "$ARCH_GNU")" >"$TMP_DIR/helm.tar.gz"
    tar -xzf "$TMP_DIR/helm.tar.gz" -C "$TMP_DIR"
    install "$TMP_DIR/${OS}-${ARCH_GNU}/helm" "$BIN_DIR/helm"
    rm -rf "$TMP_DIR"
    echo "helm: installed ($("$BIN_DIR/helm" version --template '{{.Version}}'))"
fi

# bats-core ships as a bin/+libexec/+lib/ tree, not a single relocatable
# binary (its own install.sh always creates all three under whatever
# prefix it's given) - so like node below, it gets its own .tools/bats/
# directory instead of joining the flat .tools/bin/, and scripts/env.sh
# puts .tools/bats/bin on PATH alongside it. Installed straight from its
# own GitHub source tarball, deliberately not through npm/node: it's a
# pure bash tool with no actual Node dependency, and the only reason it
# would otherwise need node bootstrapped first is npm being a convenient
# but unnecessary distribution channel for it. Installed unconditionally
# (not gated behind --lint-only): the bash test suite it runs is one of
# the standing checks in check_all.bash, which CI's --lint-only bootstrap
# still needs to pass.
if [ -x "$BATS_DIR/bin/bats" ] && version_matches "$("$BATS_DIR/bin/bats" --version | awk '{print $2}')" "$BATS_VERSION"; then
    echo "bats: already installed ($("$BATS_DIR/bin/bats" --version))"
else
    echo "bats: installing $BATS_VERSION into $BATS_DIR ..."
    TMP_DIR="$(mktemp -d)"
    FETCH_VERIFIED "$(asset_url bats "$OS" "$ARCH_GNU")" >"$TMP_DIR/bats-core.tar.gz"
    tar -xzf "$TMP_DIR/bats-core.tar.gz" -C "$TMP_DIR"
    rm -rf "$BATS_DIR"
    "$TMP_DIR/bats-core-${BATS_VERSION}/install.sh" "$BATS_DIR"
    rm -rf "$TMP_DIR"
    echo "bats: installed ($("$BATS_DIR/bin/bats" --version))"
fi

if [ "$LINT_ONLY" -eq 0 ]; then
    # node ships as a whole bin/+lib/ tree (npm/npx are symlinks resolved
    # relative to a sibling lib/node_modules/npm/, not a single relocatable
    # binary like every other tool above) -- so it gets its own .tools/node/
    # directory instead of joining the flat .tools/bin/, and scripts/env.sh puts
    # .tools/node/bin on PATH alongside .tools/bin. It exists solely to run
    # the npm-installed openspec and renovate below.
    ARCH_NODE="$(detect_arch_node)"

    if [ -x "$NODE_DIR/bin/node" ] && version_matches "$("$NODE_DIR/bin/node" --version)" "$NODE_VERSION"; then
        echo "node: already installed ($("$NODE_DIR/bin/node" --version))"
    else
        echo "node: installing $NODE_VERSION into $NODE_DIR ..."
        TMP_DIR="$(mktemp -d)"
        FETCH_VERIFIED "$(asset_url node "$OS" "$ARCH_GNU")" >"$TMP_DIR/node.tar.gz"
        tar -xzf "$TMP_DIR/node.tar.gz" -C "$TMP_DIR"
        rm -rf "$NODE_DIR"
        mv "$TMP_DIR/node-v${NODE_VERSION}-${OS}-${ARCH_NODE}" "$NODE_DIR"
        rm -rf "$TMP_DIR"
        echo "node: installed ($("$NODE_DIR/bin/node" --version))"
    fi

    # Put the freshly bootstrapped node/npm on PATH for the rest of this script:
    # openspec's own shim below has a `#!/usr/bin/env node` shebang, and npm
    # itself may shell out to `node` by name -- neither can rely on a `node`
    # that's only ever added to PATH later by scripts/env.sh in the user's own
    # shell.
    export PATH="$NODE_DIR/bin:$PATH"

    # openspec and renovate install from the committed lockfile
    # (scripts/lib/npm-tools/package-lock.json), not from a bare registry
    # version: `npm ci` verifies every transitive package's integrity hash
    # and refuses to run when the package.json generated from versions.sh
    # (npm_tools.sh) and the lockfile disagree, and --ignore-scripts keeps
    # package install scripts from running. The install is skipped only
    # when both binaries report their pinned version AND the committed
    # lockfile is byte-identical to the one last installed, so a
    # transitive-only lockfile change also reinstalls.
    #
    # --userconfig/--cache keep npm entirely inside .tools/: without them
    # npm still reads $HOME/.npmrc and writes its cache under $HOME.
    if [ -x "$BIN_DIR/openspec" ] && version_matches "$("$BIN_DIR/openspec" --version)" "$OPENSPEC_VERSION" &&
        [ -x "$BIN_DIR/renovate" ] && version_matches "$("$BIN_DIR/renovate" --version)" "$RENOVATE_VERSION" &&
        cmp -s "$NPM_TOOLS_SRC/package-lock.json" "$NPM_TOOLS_DIR/package-lock.json"; then
        echo "openspec: already installed ($("$BIN_DIR/openspec" --version))"
        echo "renovate: already installed ($("$BIN_DIR/renovate" --version))"
    else
        echo "openspec/renovate: installing $OPENSPEC_VERSION/$RENOVATE_VERSION from the lockfile into $NPM_TOOLS_DIR ..."
        rm -rf "$NPM_TOOLS_DIR"
        mkdir -p "$NPM_TOOLS_DIR"
        write_npm_tools_package_json "$NPM_TOOLS_DIR"
        cp "$NPM_TOOLS_SRC/package-lock.json" "$NPM_TOOLS_DIR/"
        "$NODE_DIR/bin/npm" ci --prefix "$NPM_TOOLS_DIR" --ignore-scripts --no-audit --no-fund \
            --userconfig="$REPO_ROOT/.tools/.npmrc" \
            --cache="$REPO_ROOT/.tools/.npm-cache"
        ln -sf ../npm/node_modules/.bin/openspec "$BIN_DIR/openspec"
        ln -sf ../npm/node_modules/.bin/renovate "$BIN_DIR/renovate"
        echo "openspec: installed ($("$BIN_DIR/openspec" --version))"
        echo "renovate: installed ($("$BIN_DIR/renovate" --version))"
    fi
else
    echo "node/openspec/renovate: skipped (--lint-only)"
fi

echo
echo "Setup complete. Run 'source scripts/env.sh' to put .tools/bin, .tools/node/bin, and .tools/bats/bin on PATH, then 'task shell:lint'."
