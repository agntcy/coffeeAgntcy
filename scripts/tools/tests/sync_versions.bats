#!/usr/bin/env bats
# Mocked end-to-end test for sync_versions.bash. The script edits the tree
# at REPO_ROOT (default: the repo that contains it). Each test points
# REPO_ROOT at a fixture and supplies NODE_IMAGE_DIGEST and UV_IMAGE_DIGEST
# so the registry is never contacted. curl is mocked to fail if it is
# called.

load '../../lib/testing.sh'

SCRIPT="$BATS_TEST_DIRNAME/../sync_versions.bash"

setup() {
    mock_setup
    mock_command curl 'echo "curl should not run" >&2; exit 99'
    FIXTURE="$BATS_TEST_TMPDIR/repo"
    rm -rf "$FIXTURE"
    OLD_VERSION="1.2.3"
    NEW_VERSION="9.9.9"
    OLD_DIGEST="sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    NEW_DIGEST="sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
    build_fixture "$OLD_VERSION" "$OLD_DIGEST"
}

teardown() {
    mock_teardown
}

build_fixture() {
    local version="$1" digest="$2"
    mkdir -p \
        "$FIXTURE/scripts/lib" \
        "$FIXTURE/docker" \
        "$FIXTURE/coffeeAGNTCY/coffee_agents/corto/exchange/frontend" \
        "$FIXTURE/coffeeAGNTCY/coffee_agents/lungo/frontend"
    printf 'NODE_VERSION="%s"\nUV_VERSION="%s"\n' "$NEW_VERSION" "$NEW_VERSION" >"$FIXTURE/scripts/lib/versions.sh"
    printf '%s %s\n' "$version" "$digest" >"$FIXTURE/scripts/lib/node-image.txt"
    printf '%s %s\n' "$version" "$digest" >"$FIXTURE/scripts/lib/uv-image.txt"
    # The real Dockerfiles take the tag from an ARG declared before FROM.
    printf '%s\n' 'ARG NODE_VERSION' "FROM node:\${NODE_VERSION}-alpine@${digest}" >"$FIXTURE/docker/Dockerfile.ui"
    printf '%s\n' 'ARG UV_VERSION' "FROM astral/uv:\${UV_VERSION}-python3.13-trixie-slim@${digest} AS base" >"$FIXTURE/docker/Dockerfile.python-agent"
    local dir
    for dir in \
        "$FIXTURE/coffeeAGNTCY/coffee_agents/corto/exchange/frontend" \
        "$FIXTURE/coffeeAGNTCY/coffee_agents/lungo/frontend"; do
        cat >"$dir/package.json" <<EOF
{
  "engines": {
    "node": ">=${version}",
    "npm": ">=11.20.0"
  }
}
EOF
        cat >"$dir/package-lock.json" <<EOF
{
  "packages": {
    "": {
      "engines": {
        "node": ">=${version}",
        "npm": ">=11.20.0"
      }
    },
    "node_modules/left-alone": {
      "engines": {
        "node": ">=${version}"
      }
    }
  }
}
EOF
        printf -- '- **Node.js** %s or higher with **npm** 11.20.0 or higher\n' "$version" >"$dir/README.md"
    done
    printf -- '- **Node.js** %s or higher with **npm** 11.20.0 or higher\n' "$version" >"$FIXTURE/TUTORIAL.md"
    printf -- '- **Node.js** %s or higher with **npm** 11.20.0 or higher\n' "$version" >"$FIXTURE/coffeeAGNTCY/coffee_agents/corto/README.md"
    printf -- '- **Node.js** %s or higher with **npm** 11.20.0 or higher\n' "$version" >"$FIXTURE/coffeeAGNTCY/coffee_agents/lungo/README.md"
}

run_sync() {
    REPO_ROOT="$FIXTURE" NODE_IMAGE_DIGEST="$NEW_DIGEST" UV_IMAGE_DIGEST="$NEW_DIGEST" run "$SCRIPT"
}

run_check() {
    REPO_ROOT="$FIXTURE" run "$SCRIPT" --check
}

# Copies the fixture so a test can show a run changed nothing.
copy_fixture() {
    local to
    to="$(mktemp -d)"
    cp -R "$FIXTURE/." "$to/"
    printf '%s' "$to"
}

# A registry mock: the auth endpoint returns a token, the manifest endpoint
# prints $MOCK_HEADERS (printf %b, so \r\n works).
mock_registry() {
    mock_command curl '
case "$*" in
    *auth.docker.io*) echo "{\"token\":\"tok\"}" ;;
    *) printf "%b" "$MOCK_HEADERS" ;;
esac'
}

# --- Node: digest, engines, docs -------------------------------------------

@test "rewrites consumers to NODE_VERSION and the supplied digest, without calling curl" {
    run_sync
    [ "$status" -eq 0 ]
    [[ "$output" != *"curl should not run"* ]]
    grep -q "^${NEW_VERSION} ${NEW_DIGEST}$" "$FIXTURE/scripts/lib/node-image.txt"
    grep -q "@${NEW_DIGEST}" "$FIXTURE/docker/Dockerfile.ui"
    grep -q ">=${NEW_VERSION}" "$FIXTURE/coffeeAGNTCY/coffee_agents/lungo/frontend/package.json"
    # The dependency copy in the lockfile is not the root floor.
    grep -q ">=${OLD_VERSION}" "$FIXTURE/coffeeAGNTCY/coffee_agents/lungo/frontend/package-lock.json"
    grep -q ">=${NEW_VERSION}" "$FIXTURE/coffeeAGNTCY/coffee_agents/lungo/frontend/package-lock.json"
    grep -q "(\`NODE_VERSION\` in \`scripts/lib/versions.sh\`)" "$FIXTURE/TUTORIAL.md"
    grep -q "\\*\\*Node.js\\*\\* ${NEW_VERSION}" "$FIXTURE/TUTORIAL.md"
    grep -q "11.20.0" "$FIXTURE/TUTORIAL.md"
}

@test "a second run leaves the fixture unchanged and still does not call curl" {
    run_sync
    [ "$status" -eq 0 ]
    local before after
    before="$(copy_fixture)"
    run_sync
    [ "$status" -eq 0 ]
    [[ "$output" == *"already match"* ]]
    after="$(copy_fixture)"
    # Compare file contents. cp -R preserves the bytes the script wrote.
    diff -ru "$before" "$after"
}

@test "fails and leaves a dependency floor alone when the root entry has no engines floor" {
    local lock="$FIXTURE/coffeeAGNTCY/coffee_agents/lungo/frontend/package-lock.json"
    printf '%s\n' '{' '  "packages": {' '    "": {' '      "engines": { "node": "^1.0.0" }' '    },' '    "node_modules/left-alone": {' "      \"engines\": { \"node\": \">=${OLD_VERSION}\" }" '    }' '  }' '}' >"$lock"
    run_sync
    [ "$status" -ne 0 ]
    [[ "$output" == *"has no root engines.node floor to rewrite"* ]]
    grep -q ">=${OLD_VERSION}" "$lock"
    ! grep -q ">=${NEW_VERSION}" "$lock"
}

@test "fails and leaves a doc alone when it has no Node.js install sentence" {
    printf '%s\n' 'Node.js is used for the UI.' >"$FIXTURE/TUTORIAL.md"
    run_sync
    [ "$status" -ne 0 ]
    [[ "$output" == *"TUTORIAL.md has no Node.js install sentence"* ]]
    [ "$(cat "$FIXTURE/TUTORIAL.md")" = 'Node.js is used for the UI.' ]
}

@test "skips an earlier versionless Node.js line and rewrites the install sentence" {
    printf '%s\n' 'Node.js powers the UI.' "- **Node.js** ${OLD_VERSION} or higher with **npm** 11.20.0 or higher" >"$FIXTURE/TUTORIAL.md"
    run_sync
    [ "$status" -eq 0 ]
    [ "$(sed -n 1p "$FIXTURE/TUTORIAL.md")" = 'Node.js powers the UI.' ]
    sed -n 2p "$FIXTURE/TUTORIAL.md" | grep -q "\\*\\*Node.js\\*\\* ${NEW_VERSION} (\`NODE_VERSION\` in \`scripts/lib/versions.sh\`) or higher"
}

@test "fails when the Dockerfile FROM node line has no pinned digest" {
    printf '%s\n' 'ARG NODE_VERSION' 'FROM node:${NODE_VERSION}-alpine' >"$FIXTURE/docker/Dockerfile.ui"
    run_sync
    [ "$status" -ne 0 ]
    [[ "$output" == *"has no digest-pinned FROM node line"* ]]
}

@test "fails on a node record line that is not '<version> sha256:<64-hex>'" {
    printf '%s\n' 'garbage' >"$FIXTURE/scripts/lib/node-image.txt"
    run_sync
    [ "$status" -ne 0 ]
    [[ "$output" == *"has a line that is not '<version> sha256:<64-hex>'"* ]]
}

@test "fails on a node record with two digest lines" {
    printf '%s %s\n%s %s\n' "$OLD_VERSION" "$OLD_DIGEST" "$OLD_VERSION" "$OLD_DIGEST" >"$FIXTURE/scripts/lib/node-image.txt"
    run_sync
    [ "$status" -ne 0 ]
    [[ "$output" == *"must contain exactly one digest line"* ]]
}

@test "fails on a supplied node digest that is not sha256:<64-hex>" {
    REPO_ROOT="$FIXTURE" NODE_IMAGE_DIGEST="sha256:short" UV_IMAGE_DIGEST="$NEW_DIGEST" run "$SCRIPT"
    [ "$status" -ne 0 ]
    [[ "$output" == *"digest must look like sha256:<64-hex>"* ]]
}

# --- uv: digest ---------------------------------------------------------------

@test "rewrites the uv digest to UV_VERSION and the supplied digest" {
    run_sync
    [ "$status" -eq 0 ]
    grep -q "^${NEW_VERSION} ${NEW_DIGEST}$" "$FIXTURE/scripts/lib/uv-image.txt"
    grep -q "@${NEW_DIGEST}" "$FIXTURE/docker/Dockerfile.python-agent"
    grep -q "python3.13-trixie-slim" "$FIXTURE/docker/Dockerfile.python-agent"
}

@test "writes both records with the versions:sync header" {
    run_sync
    [ "$status" -eq 0 ]
    [ "$(sed -n 1p "$FIXTURE/scripts/lib/node-image.txt")" = '# Manifest-list digest of node:<version>-alpine. Regenerated by task versions:sync.' ]
    [ "$(sed -n 1p "$FIXTURE/scripts/lib/uv-image.txt")" = '# Manifest-list digest of astral/uv:<version>-python3.13-trixie-slim. Regenerated by task versions:sync.' ]
}

@test "fails on a uv record line that is not '<version> sha256:<64-hex>'" {
    printf '%s\n' 'garbage' >"$FIXTURE/scripts/lib/uv-image.txt"
    run_sync
    [ "$status" -ne 0 ]
    [[ "$output" == *"uv-image.txt has a line that is not '<version> sha256:<64-hex>'"* ]]
}

@test "fails on a uv record with two digest lines" {
    printf '%s %s\n%s %s\n' "$OLD_VERSION" "$OLD_DIGEST" "$OLD_VERSION" "$OLD_DIGEST" >"$FIXTURE/scripts/lib/uv-image.txt"
    run_sync
    [ "$status" -ne 0 ]
    [[ "$output" == *"uv-image.txt must contain exactly one digest line"* ]]
}

@test "fails on a supplied uv digest that is not sha256:<64-hex>" {
    REPO_ROOT="$FIXTURE" NODE_IMAGE_DIGEST="$NEW_DIGEST" UV_IMAGE_DIGEST="sha256:short" run "$SCRIPT"
    [ "$status" -ne 0 ]
    [[ "$output" == *"digest must look like sha256:<64-hex>"* ]]
}

@test "fails when the Dockerfile FROM astral/uv line has no pinned digest" {
    printf '%s\n' 'ARG UV_VERSION' 'FROM astral/uv:${UV_VERSION}-python3.13-trixie-slim AS base' >"$FIXTURE/docker/Dockerfile.python-agent"
    run_sync
    [ "$status" -ne 0 ]
    [[ "$output" == *"has no digest-pinned FROM astral/uv line"* ]]
}

@test "leaves another FROM line with its own digest alone" {
    printf '%s\n' 'ARG UV_VERSION' \
        "FROM astral/uv:\${UV_VERSION}-python3.13-trixie-slim@${OLD_DIGEST} AS base" \
        "FROM ghcr.io/example/dir-ctl:1.0.0@${OLD_DIGEST} AS dir-ctl" >"$FIXTURE/docker/Dockerfile.python-agent"
    run_sync
    [ "$status" -eq 0 ]
    grep -q "astral/uv:.*@${NEW_DIGEST}" "$FIXTURE/docker/Dockerfile.python-agent"
    grep -q "dir-ctl:1.0.0@${OLD_DIGEST}" "$FIXTURE/docker/Dockerfile.python-agent"
}

# --- ARG defaults -----------------------------------------------------------------

@test "gives each ARG its pin as a default with the managed-by marker above it" {
    run_sync
    [ "$status" -eq 0 ]
    [ "$(sed -n 1,2p "$FIXTURE/docker/Dockerfile.ui")" = "# managed by task versions:sync
ARG NODE_VERSION=${NEW_VERSION}" ]
    [ "$(sed -n 1,2p "$FIXTURE/docker/Dockerfile.python-agent")" = "# managed by task versions:sync
ARG UV_VERSION=${NEW_VERSION}" ]
}

@test "rewrites an existing default without adding a second marker" {
    printf '%s\n' '# managed by task versions:sync' "ARG NODE_VERSION=${OLD_VERSION}" "FROM node:\${NODE_VERSION}-alpine@${OLD_DIGEST}" >"$FIXTURE/docker/Dockerfile.ui"
    run_sync
    [ "$status" -eq 0 ]
    [ "$(grep -c 'managed by task versions:sync' "$FIXTURE/docker/Dockerfile.ui")" -eq 1 ]
    grep -q "^ARG NODE_VERSION=${NEW_VERSION}$" "$FIXTURE/docker/Dockerfile.ui"
    ! grep -q "ARG NODE_VERSION=${OLD_VERSION}" "$FIXTURE/docker/Dockerfile.ui"
}

@test "leaves an ARG that a build stage declares again alone" {
    printf '%s\n' 'ARG UV_VERSION' \
        "FROM astral/uv:\${UV_VERSION}-python3.13-trixie-slim@${OLD_DIGEST} AS base" \
        'ARG UV_VERSION' 'RUN echo "$UV_VERSION"' >"$FIXTURE/docker/Dockerfile.python-agent"
    run_sync
    [ "$status" -eq 0 ]
    [ "$(grep -c '^ARG UV_VERSION' "$FIXTURE/docker/Dockerfile.python-agent")" -eq 2 ]
    [ "$(grep -c '^ARG UV_VERSION=' "$FIXTURE/docker/Dockerfile.python-agent")" -eq 1 ]
}

@test "fails when a Dockerfile has no ARG before its first FROM" {
    printf '%s\n' "FROM node:${NEW_VERSION}-alpine@${OLD_DIGEST}" >"$FIXTURE/docker/Dockerfile.ui"
    run_sync
    [ "$status" -ne 0 ]
    [[ "$output" == *"Dockerfile.ui has no ARG NODE_VERSION before its first FROM"* ]]
}

# --- Registry fetch ----------------------------------------------------------------

@test "records the digest of the last response when the registry redirects to an image index" {
    mock_registry
    export MOCK_HEADERS="HTTP/2 307\r\ncontent-type: text/html\r\ndocker-content-digest: ${OLD_DIGEST}\r\n\r\nHTTP/2 200\r\ncontent-type: application/vnd.oci.image.index.v1+json\r\ndocker-content-digest: ${NEW_DIGEST}\r\n"
    REPO_ROOT="$FIXTURE" run "$SCRIPT"
    [ "$status" -eq 0 ]
    grep -q "^${NEW_VERSION} ${NEW_DIGEST}$" "$FIXTURE/scripts/lib/node-image.txt"
    grep -q "^${NEW_VERSION} ${NEW_DIGEST}$" "$FIXTURE/scripts/lib/uv-image.txt"
    grep -q "@${NEW_DIGEST}" "$FIXTURE/docker/Dockerfile.ui"
    grep -q "@${NEW_DIGEST}" "$FIXTURE/docker/Dockerfile.python-agent"
}

@test "asks the registry for the right repository and tag for each image" {
    mock_command curl '
case "$*" in
    *"scope=repository:library/node:pull"*) echo "{\"token\":\"node-tok\"}" ;;
    *"scope=repository:astral/uv:pull"*) echo "{\"token\":\"uv-tok\"}" ;;
    *"Bearer node-tok"*"/v2/library/node/manifests/'"$NEW_VERSION"'-alpine") printf "%b" "$MOCK_NODE" ;;
    *"Bearer uv-tok"*"/v2/astral/uv/manifests/'"$NEW_VERSION"'-python3.13-trixie-slim") printf "%b" "$MOCK_UV" ;;
    *) echo "unexpected curl: $*" >&2; exit 22 ;;
esac'
    local node_digest="sha256:1111111111111111111111111111111111111111111111111111111111111111"
    local uv_digest="sha256:2222222222222222222222222222222222222222222222222222222222222222"
    export MOCK_NODE="HTTP/2 200\r\ncontent-type: application/vnd.oci.image.index.v1+json\r\ndocker-content-digest: ${node_digest}\r\n"
    export MOCK_UV="HTTP/2 200\r\ncontent-type: application/vnd.oci.image.index.v1+json\r\ndocker-content-digest: ${uv_digest}\r\n"
    REPO_ROOT="$FIXTURE" run "$SCRIPT"
    [ "$status" -eq 0 ]
    grep -q "^${NEW_VERSION} ${node_digest}$" "$FIXTURE/scripts/lib/node-image.txt"
    grep -q "^${NEW_VERSION} ${uv_digest}$" "$FIXTURE/scripts/lib/uv-image.txt"
}

@test "refuses a single-platform node manifest and leaves the node record alone" {
    mock_registry
    export MOCK_HEADERS="HTTP/2 200\r\ncontent-type: application/vnd.docker.distribution.manifest.v2+json\r\ndocker-content-digest: ${NEW_DIGEST}\r\n"
    REPO_ROOT="$FIXTURE" UV_IMAGE_DIGEST="$NEW_DIGEST" run "$SCRIPT"
    [ "$status" -ne 0 ]
    [[ "$output" == *"expected a manifest list or OCI index for node:${NEW_VERSION}-alpine"* ]]
    grep -q "^${OLD_VERSION} ${OLD_DIGEST}$" "$FIXTURE/scripts/lib/node-image.txt"
}

@test "refuses a single-platform uv manifest and leaves the uv record alone" {
    mock_registry
    export MOCK_HEADERS="HTTP/2 200\r\ncontent-type: application/vnd.oci.image.manifest.v1+json\r\ndocker-content-digest: ${NEW_DIGEST}\r\n"
    REPO_ROOT="$FIXTURE" NODE_IMAGE_DIGEST="$NEW_DIGEST" run "$SCRIPT"
    [ "$status" -ne 0 ]
    [[ "$output" == *"expected a manifest list or OCI index for astral/uv:${NEW_VERSION}-python3.13-trixie-slim"* ]]
    grep -q "^${OLD_VERSION} ${OLD_DIGEST}$" "$FIXTURE/scripts/lib/uv-image.txt"
}

@test "fails when the token response has no token" {
    mock_command curl 'echo "{}"'
    rm "$FIXTURE/scripts/lib/node-image.txt"
    REPO_ROOT="$FIXTURE" run "$SCRIPT"
    [ "$status" -ne 0 ]
    [[ "$output" == *"Docker Hub token response had no token"* ]]
}

@test "reads a token written with spaces around the colon" {
    mock_command curl '
case "$*" in
    *auth.docker.io*) echo "{\"token\" : \"tok\"}" ;;
    *) case "$*" in *"Bearer tok"*) printf "%b" "$MOCK_HEADERS" ;; *) echo "wrong token" >&2; exit 22 ;; esac ;;
esac'
    export MOCK_HEADERS="HTTP/2 200\r\ncontent-type: application/vnd.oci.image.index.v1+json\r\ndocker-content-digest: ${NEW_DIGEST}\r\n"
    REPO_ROOT="$FIXTURE" run "$SCRIPT"
    [ "$status" -eq 0 ]
    grep -q "^${NEW_VERSION} ${NEW_DIGEST}$" "$FIXTURE/scripts/lib/node-image.txt"
}

@test "reuses a record that already names the pin, with no registry call" {
    printf '%s %s\n' "$NEW_VERSION" "$NEW_DIGEST" >"$FIXTURE/scripts/lib/node-image.txt"
    printf '%s %s\n' "$NEW_VERSION" "$NEW_DIGEST" >"$FIXTURE/scripts/lib/uv-image.txt"
    REPO_ROOT="$FIXTURE" run "$SCRIPT"
    [ "$status" -eq 0 ]
    [[ "$output" != *"curl should not run"* ]]
    grep -q "@${NEW_DIGEST}" "$FIXTURE/docker/Dockerfile.ui"
    grep -q "@${NEW_DIGEST}" "$FIXTURE/docker/Dockerfile.python-agent"
}

# --- File handling ---------------------------------------------------------------

@test "keeps the mode of every file it rewrites" {
    local files=(
        "$FIXTURE/docker/Dockerfile.ui"
        "$FIXTURE/docker/Dockerfile.python-agent"
        "$FIXTURE/TUTORIAL.md"
        "$FIXTURE/coffeeAGNTCY/coffee_agents/lungo/frontend/package.json"
        "$FIXTURE/coffeeAGNTCY/coffee_agents/lungo/frontend/package-lock.json"
    )
    local f
    for f in "${files[@]}"; do chmod 644 "$f"; done
    run_sync
    [ "$status" -eq 0 ]
    for f in "${files[@]}"; do
        [ -n "$(find "$f" -perm 644)" ]
    done
}

@test "leaves no temp files behind after a failure" {
    export TMPDIR="$BATS_TEST_TMPDIR/tmp"
    mkdir -p "$TMPDIR"
    printf '%s\n' 'Node.js is used for the UI.' >"$FIXTURE/TUTORIAL.md"
    run_sync
    [ "$status" -ne 0 ]
    [ -z "$(ls -A "$TMPDIR")" ]
}

@test "rejects an unknown argument" {
    REPO_ROOT="$FIXTURE" run "$SCRIPT" --bogus
    [ "$status" -eq 2 ]
    [[ "$output" == *"usage: sync_versions.bash [--check]"* ]]
}

# --- --check ---------------------------------------------------------------------

@test "check passes on a synced tree and never calls curl" {
    run_sync
    [ "$status" -eq 0 ]
    run_check
    [ "$status" -eq 0 ]
    [[ "$output" != *"curl should not run"* ]]
    [[ "$output" == *"match"* ]]
}

@test "check fails on a stale record, names it, and changes no file" {
    local before after
    before="$(copy_fixture)"
    run_check
    [ "$status" -eq 1 ]
    [[ "$output" == *"scripts/lib/node-image.txt names ${OLD_VERSION}, but the pin is ${NEW_VERSION}"* ]]
    [[ "$output" == *"scripts/lib/uv-image.txt names ${OLD_VERSION}, but the pin is ${NEW_VERSION}"* ]]
    [[ "$output" == *"Run: task versions:sync"* ]]
    [[ "$output" != *"curl should not run"* ]]
    after="$(copy_fixture)"
    diff -ru "$before" "$after"
}

@test "check fails when a record is missing" {
    run_sync
    rm "$FIXTURE/scripts/lib/uv-image.txt"
    run_check
    [ "$status" -eq 1 ]
    [[ "$output" == *"scripts/lib/uv-image.txt names no version, but the pin is ${NEW_VERSION}"* ]]
}

@test "check fails when an ARG default differs from the pin" {
    run_sync
    sed -i.bak "s/^ARG NODE_VERSION=.*/ARG NODE_VERSION=${OLD_VERSION}/" "$FIXTURE/docker/Dockerfile.ui"
    run_check
    [ "$status" -eq 1 ]
    [[ "$output" == *"docker/Dockerfile.ui differs from what task versions:sync would write"* ]]
}

@test "check fails when the managed-by marker is missing" {
    run_sync
    grep -v 'managed by task versions:sync' "$FIXTURE/docker/Dockerfile.python-agent" >"$BATS_TEST_TMPDIR/df"
    cat "$BATS_TEST_TMPDIR/df" >"$FIXTURE/docker/Dockerfile.python-agent"
    run_check
    [ "$status" -eq 1 ]
    [[ "$output" == *"docker/Dockerfile.python-agent differs from what task versions:sync would write"* ]]
}

@test "check fails when an image digest in a Dockerfile is not the recorded one" {
    run_sync
    sed -i.bak "s/@${NEW_DIGEST}/@${OLD_DIGEST}/" "$FIXTURE/docker/Dockerfile.ui"
    run_check
    [ "$status" -eq 1 ]
    [[ "$output" == *"docker/Dockerfile.ui differs"* ]]
}

@test "check fails when an engines floor or a doc sentence differs" {
    run_sync
    sed -i.bak "s/>=${NEW_VERSION}/>=${OLD_VERSION}/" "$FIXTURE/coffeeAGNTCY/coffee_agents/lungo/frontend/package.json"
    printf -- '- **Node.js** %s (`NODE_VERSION` in `scripts/lib/versions.sh`) or higher\n' "$OLD_VERSION" >"$FIXTURE/TUTORIAL.md"
    run_check
    [ "$status" -eq 1 ]
    [[ "$output" == *"coffeeAGNTCY/coffee_agents/lungo/frontend/package.json differs"* ]]
    [[ "$output" == *"TUTORIAL.md differs"* ]]
}

@test "check leaves no temp files behind" {
    export TMPDIR="$BATS_TEST_TMPDIR/tmp"
    mkdir -p "$TMPDIR"
    run_check
    [ "$status" -eq 1 ]
    [ -z "$(ls -A "$TMPDIR")" ]
}
