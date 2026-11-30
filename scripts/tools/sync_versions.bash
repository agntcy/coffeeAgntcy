#!/usr/bin/env bash
# Rewrites every copy of the Node and uv pins that cannot read
# scripts/lib/versions.sh itself, so they match it. A human edits only
# versions.sh. This is the one generator for those copies.
#
# Node: the ARG NODE_VERSION default in docker/Dockerfile.ui, the UI base
# image manifest-list digest (record scripts/lib/node-image.txt and the
# @sha256: on the FROM node line), the root engines.node floor in both
# frontend package.json files and their lockfiles, and the Node install
# sentence in the five docs listed below.
#
# uv: the ARG UV_VERSION default in docker/Dockerfile.python-agent, and the
# astral/uv manifest-list digest (record scripts/lib/uv-image.txt and the
# @sha256: on the FROM astral/uv line).
#
# Each ARG default has the line "# managed by task versions:sync" above it.
# A digest is fetched from Docker Hub only when its record is missing or
# names another version than the pin. Otherwise the record is reused and
# nothing touches the network.
#
# With --check nothing is written and the network is never used. The
# script builds the files it would write in a temp copy and compares them
# with the committed ones. Any difference, or a digest record for another
# version than the pin, is reported and the exit status is 1.
#
# NODE_IMAGE_DIGEST and UV_IMAGE_DIGEST, when set, are used instead of a
# registry fetch (tests). REPO_ROOT, when set, is the tree to edit (tests).
# Otherwise the repo that contains this script.
#
# Usage: scripts/tools/sync_versions.bash [--check]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -z "${REPO_ROOT:-}" ]]; then
    REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
fi

# shellcheck source=scripts/lib/versions.sh
source "$REPO_ROOT/scripts/lib/versions.sh"

MODE="sync"
case "${1:-}" in
    "") ;;
    --check) MODE="check" ;;
    *)
        echo "usage: sync_versions.bash [--check]" >&2
        exit 2
        ;;
esac

# Paths below are relative to ROOT, the tree being edited. It is
# REPO_ROOT when syncing and a temp copy when checking.
ROOT="$REPO_ROOT"

NODE_IMAGE_REL="scripts/lib/node-image.txt"
NODE_DOCKERFILE_REL="docker/Dockerfile.ui"
UV_IMAGE_REL="scripts/lib/uv-image.txt"
UV_DOCKERFILE_REL="docker/Dockerfile.python-agent"
UV_TAG_SUFFIX="-python3.13-trixie-slim"

# Literal markdown backticks: the marker the version check looks for.
# shellcheck disable=SC2016
MARKER='(`NODE_VERSION` in `scripts/lib/versions.sh`)'
ARG_MARKER='# managed by task versions:sync'

DOC_RELS=(
    "TUTORIAL.md"
    "coffeeAGNTCY/coffee_agents/corto/README.md"
    "coffeeAGNTCY/coffee_agents/lungo/README.md"
    "coffeeAGNTCY/coffee_agents/corto/exchange/frontend/README.md"
    "coffeeAGNTCY/coffee_agents/lungo/frontend/README.md"
)

ENGINE_RELS=(
    "coffeeAGNTCY/coffee_agents/corto/exchange/frontend/package.json"
    "coffeeAGNTCY/coffee_agents/corto/exchange/frontend/package-lock.json"
    "coffeeAGNTCY/coffee_agents/lungo/frontend/package.json"
    "coffeeAGNTCY/coffee_agents/lungo/frontend/package-lock.json"
)

ALL_RELS=(
    "$NODE_IMAGE_REL"
    "$NODE_DOCKERFILE_REL"
    "$UV_IMAGE_REL"
    "$UV_DOCKERFILE_REL"
    "${ENGINE_RELS[@]}"
    "${DOC_RELS[@]}"
)

# Digest records that name another version than the pin, found in check
# mode where the right digest cannot be known without the network.
STALE=()

die() {
    echo "error: $*" >&2
    exit 1
}

# Scratch space for the rewrites. A rewrite is built here and copied over
# the target with cat, so the target keeps its own mode (mktemp files are
# 0600 and mv would carry that onto the file), and a die leaves nothing
# behind.
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

# First semver on the install sentence: the first line that has Node.js, a
# semver, and " or higher". An earlier versionless Node.js mention is not
# the sentence.
first_node_semver() {
    local file="$1" line
    while IFS= read -r line || [[ -n "$line" ]]; do
        if [[ "$line" == *"Node.js"* && "$line" == *" or higher"* && "$line" =~ [0-9]+\.[0-9]+\.[0-9]+ ]]; then
            printf '%s' "${BASH_REMATCH[0]}"
            return 0
        fi
    done <"$file"
    return 1
}

# read_record <relative path>: sets RECORD_VERSION and RECORD_DIGEST, both
# empty when the file does not exist.
read_record() {
    local file="$ROOT/$1"
    RECORD_VERSION=""
    RECORD_DIGEST=""
    [[ -f "$file" ]] || return 0
    local line count=0 version digest
    while IFS= read -r line || [[ -n "$line" ]]; do
        [[ "$line" =~ ^# ]] && continue
        [[ -z "$line" ]] && continue
        if [[ "$line" =~ ^([0-9]+\.[0-9]+\.[0-9]+)[[:space:]]+(sha256:[0-9a-f]{64})$ ]]; then
            version="${BASH_REMATCH[1]}"
            digest="${BASH_REMATCH[2]}"
            count=$((count + 1))
        else
            die "$file has a line that is not '<version> sha256:<64-hex>': $line"
        fi
    done <"$file"
    [[ "$count" -eq 1 ]] || die "$file must contain exactly one digest line"
    RECORD_VERSION="$version"
    RECORD_DIGEST="$digest"
}

# fetch_manifest_list_digest <registry repository> <tag>
fetch_manifest_list_digest() {
    local repo="$1" tag="$2" token headers content_type digest name
    name="${repo#library/}:${tag}"
    token="$(
        curl -fsSL "https://auth.docker.io/token?service=registry.docker.io&scope=repository:${repo}:pull" |
            sed -n 's/.*"token"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p'
    )"
    [[ -n "$token" ]] || die "Docker Hub token response had no token"
    headers="$(
        curl -fsSLI \
            -H "Authorization: Bearer ${token}" \
            -H "Accept: application/vnd.docker.distribution.manifest.list.v2+json, application/vnd.oci.image.index.v1+json" \
            "https://registry-1.docker.io/v2/${repo}/manifests/${tag}" | tr -d '\r'
    )"
    # The registry may answer with a single-platform manifest even when the
    # Accept header asks for a list, and -L can leave several response
    # headers in the output. Read the last of each, and refuse anything but
    # a manifest list or an OCI index: a single-platform digest would break
    # a multi-arch build.
    content_type="$(awk 'tolower($1) == "content-type:" { v = tolower($2) } END { print v }' <<<"$headers")"
    case "$content_type" in
        application/vnd.docker.distribution.manifest.list.v2+json* | application/vnd.oci.image.index.v1+json*) ;;
        *) die "expected a manifest list or OCI index for ${name}, got content-type: ${content_type:-<empty>}" ;;
    esac
    digest="$(awk 'tolower($1) == "docker-content-digest:" { v = $2 } END { print v }' <<<"$headers")"
    [[ "$digest" =~ ^sha256:[0-9a-f]{64}$ ]] || die "no manifest-list digest for ${name}"
    printf '%s' "$digest"
}

# resolve_digest <override> <version> <record path> <repository> <tag>
# Sets DIGEST: the override, else the record when it names the pin, else a
# registry fetch. In check mode a record for another version leaves DIGEST
# empty and is reported, because the digest cannot be known offline.
resolve_digest() {
    local override="$1" version="$2" record="$3" repo="$4" tag="$5"
    read_record "$record"
    DIGEST=""
    if [[ -n "$override" ]]; then
        DIGEST="$override"
    elif [[ "$RECORD_VERSION" == "$version" && -n "$RECORD_DIGEST" ]]; then
        DIGEST="$RECORD_DIGEST"
    elif [[ "$MODE" == "check" ]]; then
        STALE+=("$record names ${RECORD_VERSION:-no version}, but the pin is $version")
        return 0
    else
        DIGEST="$(fetch_manifest_list_digest "$repo" "$tag")"
    fi
    [[ "$DIGEST" =~ ^sha256:[0-9a-f]{64}$ ]] || die "digest must look like sha256:<64-hex>, got: $DIGEST"
}

# write_record <relative path> <image description> <version> <digest>
write_record() {
    local file="$ROOT/$1"
    mkdir -p "$(dirname "$file")"
    cat >"$file" <<EOF
# Manifest-list digest of $2. Regenerated by task versions:sync.
$3 $4
EOF
}

# rewrite_from_digest <relative path> <image prefix> <digest>
# Replaces the @sha256: on the first FROM line that names the image prefix
# (for example "node:" or "astral/uv:").
rewrite_from_digest() {
    local file="$ROOT/$1" prefix="$2" digest="$3" tmp="$TMP_DIR/out"
    awk -v digest="$digest" -v prefix="$prefix" '
        BEGIN { done = 0 }
        /^FROM / && index($0, prefix) > 0 {
            if (sub(/@sha256:[0-9a-f]+/, "@" digest)) {
                done = 1
            }
        }
        { print }
        END { if (done == 0) exit 2 }
    ' "$file" >"$tmp" || die "$file has no digest-pinned FROM ${prefix%:} line"
    cat "$tmp" >"$file"
}

# rewrite_arg_default <relative path> <ARG name> <version>
# Sets "ARG <name>=<version>" on the global ARG before the first FROM, and
# puts the managed-by marker on the line above it. An ARG declared again
# inside a build stage is left alone.
rewrite_arg_default() {
    local file="$ROOT/$1" name="$2" version="$3" tmp="$TMP_DIR/out"
    awk -v name="$name" -v ver="$version" -v marker="$ARG_MARKER" '
        BEGIN { done = 0; in_stage = 0; prev = "" }
        /^FROM[[:space:]]/ { in_stage = 1 }
        !in_stage && $0 ~ ("^ARG[[:space:]]+" name "(=.*)?[[:space:]]*$") {
            if (prev != marker) print marker
            print "ARG " name "=" ver
            prev = "ARG"
            done = 1
            next
        }
        { print; prev = $0 }
        END { if (done == 0) exit 2 }
    ' "$file" >"$tmp" || die "$file has no ARG $name before its first FROM to give a default"
    cat "$tmp" >"$file"
}

rewrite_engines() {
    local file="$ROOT/$1" tmp="$TMP_DIR/out"
    awk -v ver="$NODE_VERSION" '
        BEGIN { done = 0; in_deps = 0 }
        index($0, "\"node_modules/") > 0 { in_deps = 1 }
        done == 0 && !in_deps && $0 ~ /"node":[[:space:]]*">=[0-9]+\.[0-9]+\.[0-9]+"/ {
            sub(/>=[0-9]+\.[0-9]+\.[0-9]+/, ">=" ver)
            done = 1
        }
        { print }
        END { if (done == 0) exit 2 }
    ' "$file" >"$tmp" || die "$file has no root engines.node floor to rewrite"
    cat "$tmp" >"$file"
}

# The install sentence is the first line with Node.js, a semver, and
# " or higher" (the same line first_node_semver reads). Without one the
# script stops before writing that file.
rewrite_doc() {
    local file="$ROOT/$1" tmp="$TMP_DIR/out"
    awk -v ver="$NODE_VERSION" -v marker="$MARKER" '
        BEGIN { done = 0 }
        done == 0 && index($0, "Node.js") > 0 && index($0, " or higher") > 0 && match($0, /[0-9]+\.[0-9]+\.[0-9]+/) {
            $0 = substr($0, 1, RSTART - 1) ver substr($0, RSTART + RLENGTH)
            if (index($0, marker) == 0) {
                sub(/ or higher/, " " marker " or higher")
            }
            done = 1
        }
        { print }
        END { if (done == 0) exit 2 }
    ' "$file" >"$tmp" || die "$file has no Node.js install sentence (Node.js, a version, and 'or higher') to rewrite"
    cat "$tmp" >"$file"
}

sync_node() {
    local rel
    resolve_digest "${NODE_IMAGE_DIGEST:-}" "$NODE_VERSION" "$NODE_IMAGE_REL" library/node "${NODE_VERSION}-alpine"
    if [[ -n "$DIGEST" ]]; then
        write_record "$NODE_IMAGE_REL" "node:<version>-alpine" "$NODE_VERSION" "$DIGEST"
        rewrite_from_digest "$NODE_DOCKERFILE_REL" "node:" "$DIGEST"
    fi
    rewrite_arg_default "$NODE_DOCKERFILE_REL" NODE_VERSION "$NODE_VERSION"
    for rel in "${ENGINE_RELS[@]}"; do
        rewrite_engines "$rel"
    done
    for rel in "${DOC_RELS[@]}"; do
        rewrite_doc "$rel"
    done
}

sync_uv() {
    resolve_digest "${UV_IMAGE_DIGEST:-}" "$UV_VERSION" "$UV_IMAGE_REL" astral/uv "${UV_VERSION}${UV_TAG_SUFFIX}"
    if [[ -n "$DIGEST" ]]; then
        write_record "$UV_IMAGE_REL" "astral/uv:<version>${UV_TAG_SUFFIX}" "$UV_VERSION" "$DIGEST"
        rewrite_from_digest "$UV_DOCKERFILE_REL" "astral/uv:" "$DIGEST"
    fi
    rewrite_arg_default "$UV_DOCKERFILE_REL" UV_VERSION "$UV_VERSION"
}

# One checksum per file under ROOT, so a run that changes nothing can say so.
snapshot() {
    local rel
    for rel in "${ALL_RELS[@]}"; do
        if [[ -f "$ROOT/$rel" ]]; then
            cksum <"$ROOT/$rel"
        else
            echo "missing"
        fi
    done
}

run_sync() {
    local before after
    before="$(snapshot)"
    sync_node
    sync_uv
    after="$(snapshot)"
    if [[ "$before" == "$after" ]]; then
        echo "node and uv consumers already match $NODE_VERSION and $UV_VERSION" >&2
    else
        echo "updated node consumers to $NODE_VERSION and the uv image to $UV_VERSION" >&2
    fi
}

# Builds what a sync would write in a temp copy, with no network, and
# compares it with the committed files.
run_check() {
    local rel differs=0 message
    ROOT="$TMP_DIR/tree"
    for rel in "${ALL_RELS[@]}"; do
        if [[ -f "$REPO_ROOT/$rel" ]]; then
            mkdir -p "$(dirname "$ROOT/$rel")"
            cp -p "$REPO_ROOT/$rel" "$ROOT/$rel"
        fi
    done
    sync_node
    sync_uv
    for message in "${STALE[@]}"; do
        echo "$message" >&2
        differs=1
    done
    for rel in "${ALL_RELS[@]}"; do
        if [[ ! -f "$ROOT/$rel" ]]; then
            continue
        fi
        if [[ ! -f "$REPO_ROOT/$rel" ]] || ! cmp -s "$ROOT/$rel" "$REPO_ROOT/$rel"; then
            echo "$rel differs from what task versions:sync would write" >&2
            differs=1
        fi
    done
    if [[ "$differs" -ne 0 ]]; then
        echo "Run: task versions:sync" >&2
        exit 1
    fi
    echo "node and uv consumers match $NODE_VERSION and $UV_VERSION" >&2
}

if [[ "$MODE" == "check" ]]; then
    run_check
else
    run_sync
fi
