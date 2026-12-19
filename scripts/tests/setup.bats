#!/usr/bin/env bats
# Mocked end-to-end test for scripts/setup.sh: uses the fixture-copy trick
# (copy setup.sh plus the lib files it sources into a throwaway
# $BATS_TEST_TMPDIR/repo tree, so its own SCRIPT_DIR/REPO_ROOT computation
# resolves there instead of the real repo) combined with real,
# locally-built tarball/script fixtures for `curl` to serve - this
# exercises setup.sh's own orchestration (what it fetches, what it does
# with each fetch, its skip-when-already-installed logic) against real
# tar/install/mv behavior, without ever touching the real network or the
# real repo's actual .tools/.

load '../lib/testing.sh'

REAL_SCRIPTS_DIR="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"

setup() {
    mock_setup

    # shellcheck disable=SC1091
    source "$REAL_SCRIPTS_DIR/lib/versions.sh"

    FIXTURE_ROOT="$BATS_TEST_TMPDIR/repo"
    ASSETS="$BATS_TEST_TMPDIR/assets"
    CURL_LOG="$BATS_TEST_TMPDIR/curl.log"
    mkdir -p "$FIXTURE_ROOT/scripts/lib" "$ASSETS"
    cp -R "$REAL_SCRIPTS_DIR/lib/npm-tools" "$FIXTURE_ROOT/scripts/lib/npm-tools"
    : >"$CURL_LOG"

    cp "$REAL_SCRIPTS_DIR/setup.sh" "$FIXTURE_ROOT/scripts/setup.sh"
    cp "$REAL_SCRIPTS_DIR/lib/versions.sh" "$REAL_SCRIPTS_DIR/lib/fetch.sh" "$REAL_SCRIPTS_DIR/lib/platform.sh" "$REAL_SCRIPTS_DIR/lib/assets.sh" "$REAL_SCRIPTS_DIR/lib/npm_tools.sh" "$FIXTURE_ROOT/scripts/lib/"
    chmod +x "$FIXTURE_ROOT/scripts/setup.sh"

    build_fixture_assets
    write_fixture_checksums
    install_curl_mock
}

teardown() {
    mock_teardown
}

# Builds real, valid installer artifacts (tarballs via the real `tar`, and
# plain scripts) for every tool setup.sh fetches, so the real tar/install/
# mv commands inside setup.sh work against them unmodified - only the
# network fetch itself (`curl`) is mocked.
build_fixture_assets() {
    # task: tar.gz containing an executable at archive root, same shape as
    # actionlint's release archive below.
    mkdir -p "$ASSETS/task-src"
    printf '#!/usr/bin/env bash\necho "%s"\n' "${TASK_VERSION#v}" >"$ASSETS/task-src/task"
    chmod +x "$ASSETS/task-src/task"
    tar -czf "$ASSETS/task.tar.gz" -C "$ASSETS/task-src" task

    # actionlint / shellcheck: tar.gz containing an executable script
    # printing the pinned version, matching each tool's own real archive
    # layout (actionlint: file at archive root; shellcheck: nested in a
    # shellcheck-vVERSION/ directory).
    mkdir -p "$ASSETS/actionlint-src"
    printf '#!/usr/bin/env bash\necho "%s"\n' "$ACTIONLINT_VERSION" >"$ASSETS/actionlint-src/actionlint"
    chmod +x "$ASSETS/actionlint-src/actionlint"
    tar -czf "$ASSETS/actionlint.tar.gz" -C "$ASSETS/actionlint-src" actionlint

    mkdir -p "$ASSETS/shellcheck-src/shellcheck-v${SHELLCHECK_VERSION}"
    printf '#!/usr/bin/env bash\necho "version: %s"\n' "$SHELLCHECK_VERSION" \
        >"$ASSETS/shellcheck-src/shellcheck-v${SHELLCHECK_VERSION}/shellcheck"
    chmod +x "$ASSETS/shellcheck-src/shellcheck-v${SHELLCHECK_VERSION}/shellcheck"
    tar -czf "$ASSETS/shellcheck.tar.gz" -C "$ASSETS/shellcheck-src" "shellcheck-v${SHELLCHECK_VERSION}"

    # shfmt: fetched as a single raw binary written directly to a file, no
    # tarball involved.
    printf '#!/usr/bin/env bash\necho "v%s"\n' "$SHFMT_VERSION" >"$ASSETS/shfmt"
    chmod +x "$ASSETS/shfmt"

    # dir-mcp: a raw binary like shfmt, but a stdio MCP server with no
    # --version, so the fixture is just a tiny executable script.
    printf '#!/usr/bin/env bash\necho "dir-mcp fixture"\n' >"$ASSETS/dir-mcp"
    chmod +x "$ASSETS/dir-mcp"

    # kind and kubectl: raw binaries like dir-mcp, with a stamp (the full
    # setup records the installed version, there is nothing to compare).
    printf '#!/usr/bin/env bash\necho "kind fixture"\n' >"$ASSETS/kind"
    printf '#!/usr/bin/env bash\necho "kubectl fixture"\n' >"$ASSETS/kubectl"
    printf '#!/usr/bin/env bash\necho "dirctl fixture"\n' >"$ASSETS/dirctl"
    chmod +x "$ASSETS/kind" "$ASSETS/kubectl" "$ASSETS/dirctl"
    # helmfile: tar.gz with the helmfile binary at its root.
    mkdir -p "$ASSETS/helmfile-src"
    printf '#!/usr/bin/env bash\necho "helmfile fixture"\n' >"$ASSETS/helmfile-src/helmfile"
    chmod +x "$ASSETS/helmfile-src/helmfile"
    tar -czf "$ASSETS/helmfile.tar.gz" -C "$ASSETS/helmfile-src" helmfile

    # uv: tar.gz containing uv-<triple>/uv, the triple computed by the same
    # platform.sh setup.sh uses.
    # shellcheck disable=SC1091
    source "$REAL_SCRIPTS_DIR/lib/platform.sh"
    uv_dirname="uv-$(detect_triple_uv)"
    mkdir -p "$ASSETS/uv-src/$uv_dirname"
    printf '#!/usr/bin/env bash\necho "uv %s (fixture)"\n' "$UV_VERSION" >"$ASSETS/uv-src/$uv_dirname/uv"
    chmod +x "$ASSETS/uv-src/$uv_dirname/uv"
    tar -czf "$ASSETS/uv.tar.gz" -C "$ASSETS/uv-src" "$uv_dirname"

    # helm: tar.gz containing <os>-<arch>/helm, the directory computed by
    # the same platform.sh setup.sh uses.
    helm_dirname="$(detect_os)-$(detect_arch_gnu)"
    mkdir -p "$ASSETS/helm-src/$helm_dirname"
    printf '#!/usr/bin/env bash\necho "%s"\n' "$HELM_VERSION" >"$ASSETS/helm-src/$helm_dirname/helm"
    chmod +x "$ASSETS/helm-src/$helm_dirname/helm"
    tar -czf "$ASSETS/helm.tar.gz" -C "$ASSETS/helm-src" "$helm_dirname"

    # node: tar.gz containing node-vVERSION-OS-ARCH/bin/{node,npm} - the
    # directory name must match exactly what setup.sh itself computes at
    # runtime (real OS/arch, via the same platform.sh this test also
    # copies into the fixture), since it `mv`s that exact path.
    node_dirname="node-v${NODE_VERSION}-$(detect_os)-$(detect_arch_node)"
    mkdir -p "$ASSETS/node-src/$node_dirname/bin"
    printf '#!/usr/bin/env bash\necho "v%s"\n' "$NODE_VERSION" >"$ASSETS/node-src/$node_dirname/bin/node"
    chmod +x "$ASSETS/node-src/$node_dirname/bin/node"
    # setup.sh calls "$NODE_DIR/bin/npm" by its full path (not "npm"
    # resolved via PATH), so this fake npm - not a mock_command stub - is
    # the one that actually runs for the openspec/renovate install step
    # below. It simulates `npm ci --prefix <dir>`'s real side effect
    # (executables under <dir>/node_modules/.bin/) rather than actually
    # installing anything, and fails any subcommand other than `ci` or
    # without --ignore-scripts.
    cat >"$ASSETS/node-src/$node_dirname/bin/npm" <<EOF
#!/usr/bin/env bash
echo "\$*" >> "$BATS_TEST_TMPDIR/npm.log"
[ "\$1" = "ci" ] || { echo "fake npm: unexpected subcommand \$1" >&2; exit 1; }
[[ " \$* " == *" --ignore-scripts "* ]] || { echo "fake npm: missing --ignore-scripts" >&2; exit 1; }
prefix=""
prev=""
for arg in "\$@"; do
    [ "\$prev" = "--prefix" ] && prefix="\$arg"
    prev="\$arg"
done
mkdir -p "\$prefix/node_modules/.bin"
printf '#!/usr/bin/env bash\necho "$OPENSPEC_VERSION"\n' > "\$prefix/node_modules/.bin/openspec"
printf '#!/usr/bin/env bash\necho "$RENOVATE_VERSION"\n' > "\$prefix/node_modules/.bin/renovate"
chmod +x "\$prefix/node_modules/.bin/openspec" "\$prefix/node_modules/.bin/renovate"
EOF
    chmod +x "$ASSETS/node-src/$node_dirname/bin/npm"
    tar -czf "$ASSETS/node.tar.gz" -C "$ASSETS/node-src" "$node_dirname"

    # bats-core: tar.gz containing bats-core-VERSION/install.sh, matching
    # the real upstream project's own install.sh interface
    # (`install.sh <prefix>`, creating <prefix>/bin/bats).
    mkdir -p "$ASSETS/bats-src/bats-core-${BATS_VERSION}"
    cat >"$ASSETS/bats-src/bats-core-${BATS_VERSION}/install.sh" <<EOF
#!/bin/sh
prefix="\$1"
mkdir -p "\$prefix/bin"
printf '#!/usr/bin/env bash\necho "Bats %s"\n' "$BATS_VERSION" >"\$prefix/bin/bats"
chmod +x "\$prefix/bin/bats"
EOF
    chmod +x "$ASSETS/bats-src/bats-core-${BATS_VERSION}/install.sh"
    tar -czf "$ASSETS/bats-core.tar.gz" -C "$ASSETS/bats-src" "bats-core-${BATS_VERSION}"
}

# Writes the fixture tree's own scripts/lib/checksums.txt, pinning the
# SHA-256 of each fixture asset above under the exact URL setup.sh will
# request on this machine (via the same assets.sh), so setup.sh's checksum
# verification passes against real hashes of the fixtures.
write_fixture_checksums() {
    # shellcheck disable=SC1091
    source "$REAL_SCRIPTS_DIR/lib/assets.sh"
    # shellcheck disable=SC1091
    source "$REAL_SCRIPTS_DIR/lib/fetch.sh"
    local os arch
    os="$(detect_os)"
    arch="$(detect_arch_gnu)"
    local file tool
    : >"$FIXTURE_ROOT/scripts/lib/checksums.txt"
    for tool in actionlint bats dir-mcp dirctl helm helmfile kind kubectl node shellcheck shfmt task uv; do
        case "$tool" in
            bats) file="$ASSETS/bats-core.tar.gz" ;;
            dir-mcp | dirctl | kind | kubectl) file="$ASSETS/$tool" ;;
            shfmt) file="$ASSETS/shfmt" ;;
            *) file="$ASSETS/$tool.tar.gz" ;;
        esac
        echo "$(sha256_of "$file")  $(asset_url "$tool" "$os" "$arch")" >>"$FIXTURE_ROOT/scripts/lib/checksums.txt"
    done
}

# Mocks curl (fetch.sh's FETCH prefers curl when present, and this dev
# machine has a real one, so mocking curl - not wget - is what actually
# takes effect) to serve the fixture assets built above, keyed by a
# distinctive substring of each tool's real download URL, and to log
# every URL it was asked to fetch so a test can assert a skipped tool's
# URL was never requested.
install_curl_mock() {
    mock_command curl "
echo \"\$*\" >> '$CURL_LOG'
url=\"\${*: -1}\"
case \"\$url\" in
    *go-task/task*) cat '$ASSETS/task.tar.gz' ;;
    *kubernetes-sigs/kind*) cat '$ASSETS/kind' ;;
    *dl.k8s.io*) cat '$ASSETS/kubectl' ;;
    *helmfile/helmfile*) cat '$ASSETS/helmfile.tar.gz' ;;
    *actionlint*) cat '$ASSETS/actionlint.tar.gz' ;;
    *shellcheck*) cat '$ASSETS/shellcheck.tar.gz' ;;
    *agntcy/dir-mcp*) cat '$ASSETS/dir-mcp' ;;
    *agntcy/dir/releases*) cat '$ASSETS/dirctl' ;;
    *mvdan/sh*) cat '$ASSETS/shfmt' ;;
    *astral-sh/uv*) cat '$ASSETS/uv.tar.gz' ;;
    *get.helm.sh*) cat '$ASSETS/helm.tar.gz' ;;
    *bats-core*) cat '$ASSETS/bats-core.tar.gz' ;;
    *nodejs.org*) cat '$ASSETS/node.tar.gz' ;;
    *) echo \"mock curl: unexpected URL: \$url\" >&2; exit 1 ;;
esac
"
}

# Seeds every tool as already installed at the pinned version, except for
# any tool name passed as an argument - those are left absent so the
# script attempts a fresh install for exactly them.
seed_all_installed_except() {
    local skip=" $* "
    local bin="$FIXTURE_ROOT/.tools/bin"
    local node_dir="$FIXTURE_ROOT/.tools/node"
    local bats_dir="$FIXTURE_ROOT/.tools/bats"
    mkdir -p "$bin"

    [[ "$skip" == *" task "* ]] || {
        printf '#!/usr/bin/env bash\necho "%s"\n' "${TASK_VERSION#v}" >"$bin/task"
        chmod +x "$bin/task"
    }
    [[ "$skip" == *" actionlint "* ]] || {
        printf '#!/usr/bin/env bash\necho "%s"\n' "$ACTIONLINT_VERSION" >"$bin/actionlint"
        chmod +x "$bin/actionlint"
    }
    [[ "$skip" == *" shellcheck "* ]] || {
        printf '#!/usr/bin/env bash\necho "version: %s"\n' "$SHELLCHECK_VERSION" >"$bin/shellcheck"
        chmod +x "$bin/shellcheck"
    }
    [[ "$skip" == *" dir-mcp "* ]] || {
        printf '#!/usr/bin/env bash\necho "dir-mcp fixture"\n' >"$bin/dir-mcp"
        chmod +x "$bin/dir-mcp"
        mkdir -p "$FIXTURE_ROOT/.tools/stamps"
        printf '%s\n' "$DIR_MCP_VERSION" >"$FIXTURE_ROOT/.tools/stamps/dir-mcp"
    }
    [[ "$skip" == *" cluster-tools "* ]] || {
        mkdir -p "$FIXTURE_ROOT/.tools/stamps"
        local cluster_tool version
        for cluster_tool in dirctl helmfile kind kubectl; do
            case "$cluster_tool" in
                dirctl) version="$DIRCTL_VERSION" ;;
                helmfile) version="$HELMFILE_VERSION" ;;
                kind) version="$KIND_VERSION" ;;
                kubectl) version="$KUBECTL_VERSION" ;;
            esac
            printf '#!/usr/bin/env bash\necho "%s fixture"\n' "$cluster_tool" >"$bin/$cluster_tool"
            chmod +x "$bin/$cluster_tool"
            printf '%s\n' "$version" >"$FIXTURE_ROOT/.tools/stamps/$cluster_tool"
        done
    }
    [[ "$skip" == *" shfmt "* ]] || {
        printf '#!/usr/bin/env bash\necho "v%s"\n' "$SHFMT_VERSION" >"$bin/shfmt"
        chmod +x "$bin/shfmt"
    }
    [[ "$skip" == *" uv "* ]] || {
        printf '#!/usr/bin/env bash\necho "uv %s (fixture)"\n' "$UV_VERSION" >"$bin/uv"
        chmod +x "$bin/uv"
    }
    [[ "$skip" == *" helm "* ]] || {
        printf '#!/usr/bin/env bash\necho "%s"\n' "$HELM_VERSION" >"$bin/helm"
        chmod +x "$bin/helm"
    }
    [[ "$skip" == *" bats "* ]] || {
        mkdir -p "$bats_dir/bin"
        printf '#!/usr/bin/env bash\necho "Bats %s"\n' "$BATS_VERSION" >"$bats_dir/bin/bats"
        chmod +x "$bats_dir/bin/bats"
    }
    [[ "$skip" == *" node "* ]] || {
        mkdir -p "$node_dir/bin"
        printf '#!/usr/bin/env bash\necho "v%s"\n' "$NODE_VERSION" >"$node_dir/bin/node"
        chmod +x "$node_dir/bin/node"
        printf '#!/usr/bin/env bash\necho "npm should not run"\n' >"$node_dir/bin/npm"
        chmod +x "$node_dir/bin/npm"
    }
    [[ "$skip" == *" openspec "* ]] || {
        mkdir -p "$FIXTURE_ROOT/.tools/npm"
        cp "$FIXTURE_ROOT/scripts/lib/npm-tools/package-lock.json" "$FIXTURE_ROOT/.tools/npm/"
        printf '#!/usr/bin/env bash\necho "%s"\n' "$OPENSPEC_VERSION" >"$bin/openspec"
        printf '#!/usr/bin/env bash\necho "%s"\n' "$RENOVATE_VERSION" >"$bin/renovate"
        chmod +x "$bin/openspec" "$bin/renovate"
    }
}

@test "fresh clone: task setup installs every pinned tool from scratch" {
    run "$FIXTURE_ROOT/scripts/setup.sh"
    [ "$status" -eq 0 ]

    [ -x "$FIXTURE_ROOT/.tools/bin/task" ]
    [ "$("$FIXTURE_ROOT/.tools/bin/task" --version)" = "${TASK_VERSION#v}" ]

    [ -x "$FIXTURE_ROOT/.tools/bin/actionlint" ]
    [ "$("$FIXTURE_ROOT/.tools/bin/actionlint" -version)" = "$ACTIONLINT_VERSION" ]

    [ -x "$FIXTURE_ROOT/.tools/bin/shellcheck" ]
    [ "$("$FIXTURE_ROOT/.tools/bin/shellcheck" --version)" = "version: $SHELLCHECK_VERSION" ]

    [ -x "$FIXTURE_ROOT/.tools/bin/shfmt" ]
    [ "$("$FIXTURE_ROOT/.tools/bin/shfmt" --version)" = "v$SHFMT_VERSION" ]

    [ -x "$FIXTURE_ROOT/.tools/bin/uv" ]
    [[ "$("$FIXTURE_ROOT/.tools/bin/uv" --version)" == "uv $UV_VERSION"* ]]

    [ -x "$FIXTURE_ROOT/.tools/bin/helm" ]
    [ "$("$FIXTURE_ROOT/.tools/bin/helm" version --template '{{.Version}}')" = "$HELM_VERSION" ]

    [ -x "$FIXTURE_ROOT/.tools/bats/bin/bats" ]
    [ "$("$FIXTURE_ROOT/.tools/bats/bin/bats" --version)" = "Bats $BATS_VERSION" ]

    [ -x "$FIXTURE_ROOT/.tools/node/bin/node" ]
    [ "$("$FIXTURE_ROOT/.tools/node/bin/node" --version)" = "v$NODE_VERSION" ]

    [ -x "$FIXTURE_ROOT/.tools/bin/openspec" ]
    [ "$("$FIXTURE_ROOT/.tools/bin/openspec" --version)" = "$OPENSPEC_VERSION" ]

    [ -x "$FIXTURE_ROOT/.tools/bin/dir-mcp" ]
    cmp "$ASSETS/dir-mcp" "$FIXTURE_ROOT/.tools/bin/dir-mcp"
    [ "$(cat "$FIXTURE_ROOT/.tools/stamps/dir-mcp")" = "$DIR_MCP_VERSION" ]

    [ -x "$FIXTURE_ROOT/.tools/bin/dirctl" ]
    cmp "$ASSETS/dirctl" "$FIXTURE_ROOT/.tools/bin/dirctl"
    [ "$(cat "$FIXTURE_ROOT/.tools/stamps/dirctl")" = "$DIRCTL_VERSION" ]
    [ -x "$FIXTURE_ROOT/.tools/bin/kind" ]
    [ "$(cat "$FIXTURE_ROOT/.tools/stamps/kind")" = "$KIND_VERSION" ]
    [ -x "$FIXTURE_ROOT/.tools/bin/kubectl" ]
    [ "$(cat "$FIXTURE_ROOT/.tools/stamps/kubectl")" = "$KUBECTL_VERSION" ]
    [ -x "$FIXTURE_ROOT/.tools/bin/helmfile" ]
    [ "$("$FIXTURE_ROOT/.tools/bin/helmfile")" = "helmfile fixture" ]
    [ "$(cat "$FIXTURE_ROOT/.tools/stamps/helmfile")" = "$HELMFILE_VERSION" ]

    grep -q "go-task/task" "$CURL_LOG"
    grep -q "nodejs.org" "$CURL_LOG"
    [ -x "$FIXTURE_ROOT/.tools/bin/renovate" ]
    [ "$("$FIXTURE_ROOT/.tools/bin/renovate" --version)" = "$RENOVATE_VERSION" ]
    [ -s "$FIXTURE_ROOT/.tools/npm/package-lock.json" ]

    grep -q -- "^ci --prefix $FIXTURE_ROOT/.tools/npm " "$BATS_TEST_TMPDIR/npm.log"
}

@test "already installed at the pinned version: skips every fetch" {
    seed_all_installed_except
    run "$FIXTURE_ROOT/scripts/setup.sh"
    [ "$status" -eq 0 ]

    [[ "$output" == *"task: already installed"* ]]
    [[ "$output" == *"actionlint: already installed"* ]]
    [[ "$output" == *"shellcheck: already installed"* ]]
    [[ "$output" == *"dir-mcp: already installed"* ]]
    [[ "$output" == *"shfmt: already installed"* ]]
    [[ "$output" == *"uv: already installed"* ]]
    [[ "$output" == *"helm: already installed"* ]]
    [[ "$output" == *"bats: already installed"* ]]
    [[ "$output" == *"node: already installed"* ]]
    [[ "$output" == *"openspec: already installed"* ]]
    [[ "$output" == *"renovate: already installed"* ]]

    [ ! -s "$CURL_LOG" ]
    [ ! -f "$BATS_TEST_TMPDIR/npm.log" ]
}

@test "a version-mismatched tool is reinstalled while others are left alone" {
    seed_all_installed_except shfmt
    # Corrupt shfmt's own reported version so it looks stale.
    printf '#!/usr/bin/env bash\necho "v0.0.1"\n' >"$FIXTURE_ROOT/.tools/bin/shfmt"
    chmod +x "$FIXTURE_ROOT/.tools/bin/shfmt"

    run "$FIXTURE_ROOT/scripts/setup.sh"
    [ "$status" -eq 0 ]

    [[ "$output" == *"shfmt: installing $SHFMT_VERSION"* ]]
    [ "$("$FIXTURE_ROOT/.tools/bin/shfmt" --version)" = "v$SHFMT_VERSION" ]

    [[ "$output" == *"task: already installed"* ]]
    [[ "$output" == *"actionlint: already installed"* ]]
    [ ! -f "$BATS_TEST_TMPDIR/npm.log" ]
}

@test "a downloaded archive whose checksum does not match the pin is rejected" {
    seed_all_installed_except shfmt
    # Serve something other than what checksums.txt pinned for shfmt.
    printf 'tampered\n' >"$ASSETS/shfmt"

    run "$FIXTURE_ROOT/scripts/setup.sh"
    [ "$status" -ne 0 ]

    [[ "$output" == *"checksum mismatch"* ]]
    [ ! -e "$FIXTURE_ROOT/.tools/bin/shfmt" ]
}

@test "bash older than 4.4 is refused before any install" {
    run env SETUP_BASH_MAJOR=3 SETUP_BASH_MINOR=2 "$FIXTURE_ROOT/scripts/setup.sh"
    [ "$status" -eq 1 ]
    [[ "$output" == *"error: bash 4.4 or newer is required (this is 3.2)"* ]]
    [[ "$output" == *"brew install bash"* ]]
    [ ! -s "$CURL_LOG" ]
    [ ! -e "$FIXTURE_ROOT/.tools/bin/task" ]
}

@test "bash 4.3 is refused before any install" {
    run env SETUP_BASH_MAJOR=4 SETUP_BASH_MINOR=3 "$FIXTURE_ROOT/scripts/setup.sh"
    [ "$status" -eq 1 ]
    [[ "$output" == *"error: bash 4.4 or newer is required (this is 4.3)"* ]]
    [ ! -s "$CURL_LOG" ]
    [ ! -e "$FIXTURE_ROOT/.tools/bin/task" ]
}

@test "a tool whose download URL has no pinned checksum is rejected before any fetch" {
    seed_all_installed_except task
    grep -v "go-task/task" "$FIXTURE_ROOT/scripts/lib/checksums.txt" >"$BATS_TEST_TMPDIR/trimmed"
    mv "$BATS_TEST_TMPDIR/trimmed" "$FIXTURE_ROOT/scripts/lib/checksums.txt"

    run "$FIXTURE_ROOT/scripts/setup.sh"
    [ "$status" -ne 0 ]

    [[ "$output" == *"no pinned checksum"* ]]
    [ ! -s "$CURL_LOG" ]
}

@test "a lockfile change with unchanged tool versions reinstalls the npm tools" {
    # node is left unseeded so the fixture's fake npm (which really creates
    # the npm tools) is the one setup.sh runs, not the "npm should not run" stub.
    seed_all_installed_except node
    # Same openspec/renovate versions, different installed lockfile.
    echo '{"stale": true}' >"$FIXTURE_ROOT/.tools/npm/package-lock.json"

    run "$FIXTURE_ROOT/scripts/setup.sh"
    [ "$status" -eq 0 ]

    [[ "$output" == *"openspec/renovate: installing"* ]]
    cmp "$FIXTURE_ROOT/scripts/lib/npm-tools/package-lock.json" "$FIXTURE_ROOT/.tools/npm/package-lock.json"
    [[ "$output" == *"task: already installed"* ]]
}

@test "a stale npm tool version reinstalls the npm tools" {
    # node is left unseeded so the fixture's fake npm (which really creates
    # the npm tools) is the one setup.sh runs, not the "npm should not run" stub.
    seed_all_installed_except node
    printf '#!/usr/bin/env bash\necho "0.0.1"\n' >"$FIXTURE_ROOT/.tools/bin/renovate"

    run "$FIXTURE_ROOT/scripts/setup.sh"
    [ "$status" -eq 0 ]

    [[ "$output" == *"openspec/renovate: installing"* ]]
    [ "$("$FIXTURE_ROOT/.tools/bin/renovate" --version)" = "$RENOVATE_VERSION" ]
}

@test "dir-mcp already installed at the pinned version is not fetched again" {
    seed_all_installed_except

    run "$FIXTURE_ROOT/scripts/setup.sh"
    [ "$status" -eq 0 ]

    [[ "$output" == *"dir-mcp: already installed"* ]]
    ! grep -q "dir-mcp" "$CURL_LOG"
}

@test "a dir-mcp stamp naming another version reinstalls it and rewrites the stamp" {
    seed_all_installed_except
    printf '0.0.1\n' >"$FIXTURE_ROOT/.tools/stamps/dir-mcp"

    run "$FIXTURE_ROOT/scripts/setup.sh"
    [ "$status" -eq 0 ]

    [[ "$output" == *"dir-mcp: installing $DIR_MCP_VERSION"* ]]
    grep -q "dir-mcp" "$CURL_LOG"
    [ "$(cat "$FIXTURE_ROOT/.tools/stamps/dir-mcp")" = "$DIR_MCP_VERSION" ]
}

@test "a dir-mcp binary without a stamp is reinstalled and stamped" {
    seed_all_installed_except
    rm "$FIXTURE_ROOT/.tools/stamps/dir-mcp"

    run "$FIXTURE_ROOT/scripts/setup.sh"
    [ "$status" -eq 0 ]

    [[ "$output" == *"dir-mcp: installing $DIR_MCP_VERSION"* ]]
    [ "$(cat "$FIXTURE_ROOT/.tools/stamps/dir-mcp")" = "$DIR_MCP_VERSION" ]
}

@test "a dir-mcp download whose checksum does not match the pin is rejected" {
    seed_all_installed_except dir-mcp
    printf 'tampered\n' >"$ASSETS/dir-mcp"

    run "$FIXTURE_ROOT/scripts/setup.sh"
    [ "$status" -ne 0 ]

    [[ "$output" == *"checksum mismatch"* ]]
    [ ! -e "$FIXTURE_ROOT/.tools/bin/dir-mcp" ]
    [ ! -e "$FIXTURE_ROOT/.tools/stamps/dir-mcp" ]
}

@test "--lint-only does not install or fetch dir-mcp" {
    run "$FIXTURE_ROOT/scripts/setup.sh" --lint-only
    [ "$status" -eq 0 ]

    [[ "$output" == *"dir-mcp: skipped (--lint-only)"* ]]
    [ ! -e "$FIXTURE_ROOT/.tools/bin/dir-mcp" ]
    ! grep -q "dir-mcp" "$CURL_LOG"
}

@test "the cluster tools already installed at the pinned versions are not fetched again" {
    seed_all_installed_except

    run "$FIXTURE_ROOT/scripts/setup.sh"
    [ "$status" -eq 0 ]

    [[ "$output" == *"dirctl: already installed"* ]]
    [[ "$output" == *"kind: already installed"* ]]
    [[ "$output" == *"kubectl: already installed"* ]]
    [[ "$output" == *"helmfile: already installed"* ]]
    ! grep -qE "agntcy/dir/releases|kubernetes-sigs/kind|dl.k8s.io|helmfile/helmfile" "$CURL_LOG"
}

@test "a stamp naming another version reinstalls the cluster tools" {
    seed_all_installed_except
    printf '0.0.1\n' >"$FIXTURE_ROOT/.tools/stamps/dirctl"
    printf '0.0.1\n' >"$FIXTURE_ROOT/.tools/stamps/kind"
    printf '0.0.1\n' >"$FIXTURE_ROOT/.tools/stamps/kubectl"
    printf '0.0.1\n' >"$FIXTURE_ROOT/.tools/stamps/helmfile"

    run "$FIXTURE_ROOT/scripts/setup.sh"
    [ "$status" -eq 0 ]

    [[ "$output" == *"dirctl: installing $DIRCTL_VERSION"* ]]
    [[ "$output" == *"kind: installing $KIND_VERSION"* ]]
    [[ "$output" == *"kubectl: installing $KUBECTL_VERSION"* ]]
    [[ "$output" == *"helmfile: installing $HELMFILE_VERSION"* ]]
    [ "$(cat "$FIXTURE_ROOT/.tools/stamps/dirctl")" = "$DIRCTL_VERSION" ]
    [ "$(cat "$FIXTURE_ROOT/.tools/stamps/kind")" = "$KIND_VERSION" ]
    [ "$(cat "$FIXTURE_ROOT/.tools/stamps/kubectl")" = "$KUBECTL_VERSION" ]
    [ "$(cat "$FIXTURE_ROOT/.tools/stamps/helmfile")" = "$HELMFILE_VERSION" ]
}

@test "a cluster tool download whose checksum does not match the pin is rejected" {
    seed_all_installed_except cluster-tools
    printf 'tampered\n' >"$ASSETS/kind"

    run "$FIXTURE_ROOT/scripts/setup.sh"
    [ "$status" -ne 0 ]

    [[ "$output" == *"checksum mismatch"* ]]
    [ ! -e "$FIXTURE_ROOT/.tools/stamps/kind" ]
}

@test "--lint-only does not install or fetch the cluster tools" {
    run "$FIXTURE_ROOT/scripts/setup.sh" --lint-only
    [ "$status" -eq 0 ]

    [[ "$output" == *"dirctl/helmfile/kind/kubectl: skipped (--lint-only)"* ]]
    [ ! -e "$FIXTURE_ROOT/.tools/bin/kind" ]
    ! grep -qE "agntcy/dir/releases|kubernetes-sigs/kind|dl.k8s.io|helmfile/helmfile" "$CURL_LOG"
}
