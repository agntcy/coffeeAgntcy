#!/usr/bin/env bash
# Rewrites every copy of the Node, uv and dir-mcp image pins that cannot read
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
# dir-mcp: the ARG DIR_MCP_VERSION default in docker/Dockerfile.python-agent,
# the dir-mcp image digest (record scripts/lib/dir-mcp-image.txt and the
# @sha256: on the FROM ghcr.io/agntcy/dir-mcp line), and the literal image:
# line of the dir-mcp service in the lungo and recruiter compose files, which
# cannot read an ARG. The digest comes from ghcr.io.
#
# dirctl: DIRCTL_VERSION (v<major>.<minor>.<patch>) is the version of the whole
# agntcy/dir release, whose dirctl binary, dir-ctl image and dir-apiserver
# image share one tag. The generator rewrites the dir-ctl FROM line in
# docker/Dockerfile.python-agent and the dir-apiserver image: line in the lungo
# and recruiter compose files (tag and digest, records
# scripts/lib/dir-ctl-image.txt and scripts/lib/dir-apiserver-image.txt), the
# recruiter test constant DIRCTL_VERSION, the Directory version the lungo UI
# shows (the Helm values, .env.example and urls.ts), the download hint of
# push_oasf_records.sh and the Directory version in two docs.
#
# The Directory API server settings are the upstream file at that tag
# (scripts/lib/dir-apiserver-upstream.env, fetched from raw.githubusercontent.com
# only when its first line names another tag than the pin) with an overlay
# applied: apiserver.env is generated next to its apiserver.overrides.env,
# which holds only our deviations. An overlay key the upstream file does not
# have fails the run, so a setting that upstream removed cannot linger.
#
# Each ARG default, and each compose image line, has the line
# "# managed by task versions:sync" above it.
# A digest is fetched from its registry (Docker Hub for node and uv, ghcr.io
# for dir-mcp) only when its record is missing or names another version than
# the pin. Otherwise the record is reused and nothing touches the network.
#
# DIR_MCP_VERSION must be a plain <major>.<minor>.<patch> version, because
# the digest record reader accepts nothing else. Both modes refuse any other
# value before they write a file.
#
# With --check nothing is written and the network is never used. The
# script builds the files it would write in a temp copy and compares them
# with the committed ones. Any difference, or a digest record for another
# version than the pin, is reported and the exit status is 1.
#
# NODE_IMAGE_DIGEST, UV_IMAGE_DIGEST, DIR_MCP_IMAGE_DIGEST, DIR_CTL_IMAGE_DIGEST
# and DIR_APISERVER_IMAGE_DIGEST, when set, are used instead of a registry
# fetch, and DIR_APISERVER_ENV_UPSTREAM, a file, instead of the upstream
# apiserver.env download (tests). REPO_ROOT, when set, is the tree to edit (tests).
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
DIR_MCP_IMAGE_REL="scripts/lib/dir-mcp-image.txt"
DIR_MCP_DOCKERFILE_REL="docker/Dockerfile.python-agent"
DIR_MCP_REPOSITORY="ghcr.io/agntcy/dir-mcp"
DIR_CTL_IMAGE_REL="scripts/lib/dir-ctl-image.txt"
DIR_CTL_REPOSITORY="ghcr.io/agntcy/dir-ctl"
DIR_APISERVER_IMAGE_REL="scripts/lib/dir-apiserver-image.txt"
DIR_APISERVER_REPOSITORY="ghcr.io/agntcy/dir-apiserver"
UPSTREAM_ENV_REL="scripts/lib/dir-apiserver-upstream.env"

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

DIR_MCP_COMPOSE_RELS=(
    "coffeeAGNTCY/coffee_agents/lungo/docker-compose.yaml"
    "coffeeAGNTCY/coffee_agents/recruiter/docker/docker-compose.yaml"
)

DIR_APISERVER_COMPOSE_RELS=("${DIR_MCP_COMPOSE_RELS[@]}")

# Files that show or use the DIRCTL_VERSION tag as text. Each must hold at
# least one version after one of the DIRCTL_TOKEN_CONTEXTS.
DIRCTL_TOKEN_RELS=(
    "coffeeAGNTCY/coffee_agents/recruiter/tests/integration/conftest.py"
    "coffeeAGNTCY/coffee_agents/lungo/deployment/helm/local-cluster/values.yaml"
    "coffeeAGNTCY/coffee_agents/lungo/deployment/helm/ui/values.yaml"
    "coffeeAGNTCY/coffee_agents/lungo/frontend/.env.example"
    "coffeeAGNTCY/coffee_agents/lungo/frontend/src/urls.ts"
    "coffeeAGNTCY/coffee_agents/lungo/scripts/push_oasf_records.sh"
    "coffeeAGNTCY/coffee_agents/lungo/docs/agent_directory_integration.md"
    "coffeeAGNTCY/coffee_agents/recruiter/README.md"
)

# The texts that come right before a Directory version in those files,
# separated by |. Only a v<x>.<y>.<z> right after one is rewritten, so the
# version of another tool on the same line (zot, postgres) stays.
# shellcheck disable=SC2016
DIRCTL_TOKEN_CONTEXTS='AGNTCY Directory |dir-apiserver:|dir-ctl:|dirctl` |CLI tool (|VITE_DIRECTORY_VERSION: |VITE_DIRECTORY_VERSION=|directoryVersion: "|DIRCTL_VERSION = "|agntcy/dir/releases/download/'

# The generated apiserver.env files. Next to each is its overlay,
# apiserver.overrides.env, which a human edits.
DIR_ENV_RELS=(
    "coffeeAGNTCY/coffee_agents/lungo/config/docker/dir/apiserver.env"
    "coffeeAGNTCY/coffee_agents/recruiter/docker/configs/dir/apiserver.env"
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
    "$DIR_MCP_IMAGE_REL"
    "${DIR_MCP_COMPOSE_RELS[@]}"
    "${ENGINE_RELS[@]}"
    "${DOC_RELS[@]}"
    "$DIR_CTL_IMAGE_REL"
    "$DIR_APISERVER_IMAGE_REL"
    "$UPSTREAM_ENV_REL"
    "${DIRCTL_TOKEN_RELS[@]}"
    "${DIR_ENV_RELS[@]}"
)

# Files the generator reads and never writes.
INPUT_RELS=()
for env_rel in "${DIR_ENV_RELS[@]}"; do
    INPUT_RELS+=("${env_rel%apiserver.env}apiserver.overrides.env")
done
unset env_rel

# Digest records that name another version than the pin, found in check
# mode where the right digest cannot be known without the network.
STALE=()

die() {
    echo "error: $*" >&2
    exit 1
}

# The digest record reader accepts only a plain x.y.z version, so a pin with
# a suffix such as -mcp.1 would be written to a record that no later run can
# read. Stop before anything is written.
validate_dir_mcp_version() {
    if [[ ! "$DIR_MCP_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        die "DIR_MCP_VERSION must be a plain <major>.<minor>.<patch> version, got ${DIR_MCP_VERSION}: a -mcp.<build> suffix is not supported"
    fi
}

validate_dirctl_version() {
    if [[ ! "$DIRCTL_VERSION" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        die "DIRCTL_VERSION must be v<major>.<minor>.<patch>, got ${DIRCTL_VERSION}"
    fi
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
        if [[ "$line" =~ ^(v?[0-9]+\.[0-9]+\.[0-9]+)[[:space:]]+(sha256:[0-9a-f]{64})$ ]]; then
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
# A repository that starts with ghcr.io/ is read from ghcr.io, any other
# from Docker Hub.
fetch_manifest_list_digest() {
    local repo="$1" tag="$2" token headers content_type digest name
    local token_url registry_host registry_label
    case "$repo" in
        ghcr.io/*)
            name="${repo}:${tag}"
            repo="${repo#ghcr.io/}"
            token_url="https://ghcr.io/token?service=ghcr.io&scope=repository:${repo}:pull"
            registry_host="ghcr.io"
            registry_label="ghcr.io"
            ;;
        *)
            name="${repo#library/}:${tag}"
            token_url="https://auth.docker.io/token?service=registry.docker.io&scope=repository:${repo}:pull"
            registry_host="registry-1.docker.io"
            registry_label="Docker Hub"
            ;;
    esac
    token="$(
        curl -fsSL "$token_url" |
            sed -n 's/.*"token"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p'
    )"
    [[ -n "$token" ]] || die "${registry_label} token response had no token"
    headers="$(
        curl -fsSLI \
            -H "Authorization: Bearer ${token}" \
            -H "Accept: application/vnd.docker.distribution.manifest.list.v2+json, application/vnd.oci.image.index.v1+json" \
            "https://${registry_host}/v2/${repo}/manifests/${tag}" | tr -d '\r'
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

# rewrite_compose_image <relative path> <image prefix> <version> <digest>
# Replaces the tag and digest of every digest-pinned image: line that names
# the image prefix (for example "ghcr.io/agntcy/dir-mcp:"), keeping its
# indentation and any trailing comment, and puts the managed-by marker on
# the line above each.
rewrite_compose_image() {
    local file="$ROOT/$1" prefix="$2" version="$3" digest="$4" tmp="$TMP_DIR/out"
    awk -v prefix="$prefix" -v ver="$version" -v digest="$digest" -v marker="$ARG_MARKER" '
        BEGIN { done = 0; prev = "" }
        {
            line = $0
            if (match(line, /^[[:space:]]*image:[[:space:]]+/)) {
                head = substr(line, 1, RLENGTH)
                rest = substr(line, RLENGTH + 1)
                if (index(rest, prefix) == 1 && match(rest, /^[^@[:space:]]+@sha256:[0-9a-f]+/)) {
                    tail = substr(rest, RLENGTH + 1)
                    match(line, /^[[:space:]]*/)
                    indent = substr(line, 1, RLENGTH)
                    if (prev != indent marker) print indent marker
                    print head prefix ver "@" digest tail
                    prev = "image"
                    done = 1
                    next
                }
            }
            print line
            prev = line
        }
        END { if (done == 0) exit 2 }
    ' "$file" >"$tmp" || die "$file has no digest-pinned ${prefix%:} image line"
    cat "$tmp" >"$file"
}

# rewrite_from_tag_digest <relative path> <image prefix> <tag> <digest>
# Sets the tag and the digest on the first FROM line that names the image
# prefix (for example "ghcr.io/agntcy/dir-ctl:"), keeping the rest of the line.
rewrite_from_tag_digest() {
    local file="$ROOT/$1" prefix="$2" tag="$3" digest="$4" tmp="$TMP_DIR/out"
    awk -v prefix="$prefix" -v tag="$tag" -v digest="$digest" '
        BEGIN { done = 0 }
        done == 0 && /^FROM / && (i = index($0, prefix)) > 0 {
            rest = substr($0, i + length(prefix))
            if (match(rest, /^[^@[:space:]]+@sha256:[0-9a-f]+/)) {
                $0 = substr($0, 1, i - 1) prefix tag "@" digest substr(rest, RLENGTH + 1)
                done = 1
            }
        }
        { print }
        END { if (done == 0) exit 2 }
    ' "$file" >"$tmp" || die "$file has no digest-pinned FROM ${prefix%:} line"
    cat "$tmp" >"$file"
}

# rewrite_dirctl_tokens <relative path>: sets DIRCTL_VERSION on every
# v<x>.<y>.<z> that follows one of the DIRCTL_TOKEN_CONTEXTS.
rewrite_dirctl_tokens() {
    local rel="$1" file="$ROOT/$1" tmp="$TMP_DIR/out"
    CONTEXTS="$DIRCTL_TOKEN_CONTEXTS" VER="$DIRCTL_VERSION" awk '
        BEGIN { n = split(ENVIRON["CONTEXTS"], ctx, "|"); ver = ENVIRON["VER"]; done = 0 }
        {
            line = $0
            for (c = 1; c <= n; c++) {
                out = ""
                while ((i = index(line, ctx[c])) > 0) {
                    out = out substr(line, 1, i - 1 + length(ctx[c]))
                    line = substr(line, i + length(ctx[c]))
                    if (match(line, /^v[0-9]+\.[0-9]+\.[0-9]+/)) {
                        line = ver substr(line, RLENGTH + 1)
                        done = 1
                    }
                }
                line = out line
            }
            print line
        }
        END { if (done == 0) exit 2 }
    ' "$file" >"$tmp" || die "$rel has no Directory version to rewrite"
    cat "$tmp" >"$file"
}

# upstream_env_tag: the tag the snapshot names on its first line, empty when
# the snapshot is missing or has no such line.
upstream_env_tag() {
    local file="$ROOT/$UPSTREAM_ENV_REL" first
    [[ -f "$file" ]] || return 0
    IFS= read -r first <"$file" || true
    if [[ "$first" =~ ^\#\ Upstream\ agntcy/dir\ (v[0-9]+\.[0-9]+\.[0-9]+)\ install/docker/apiserver\.env, ]]; then
        printf '%s' "${BASH_REMATCH[1]}"
    fi
}

# write_apiserver_env <generated relative path>: the upstream snapshot with
# the overlay's values in place of the upstream ones, under a header.
write_apiserver_env() {
    local rel="$1" overlay key line tag="$DIRCTL_VERSION" tmp="$TMP_DIR/env"
    local overlay_rel="${rel%apiserver.env}apiserver.overrides.env"
    overlay="$ROOT/$overlay_rel"
    [[ -f "$overlay" ]] || die "$overlay_rel is missing: it holds the settings that differ from the upstream apiserver.env"
    while IFS= read -r line || [[ -n "$line" ]]; do
        [[ "$line" =~ ^([A-Za-z0-9_]+)= ]] || continue
        key="${BASH_REMATCH[1]}"
        grep -q "^${key}=" "$ROOT/$UPSTREAM_ENV_REL" ||
            die "$overlay_rel sets $key, which the upstream file for $tag does not have"
    done <"$overlay"
    {
        echo "# Generated by task versions:sync from $UPSTREAM_ENV_REL (agntcy/dir $tag)"
        echo "# and apiserver.overrides.env next to this file. Do not edit: change the overlay."
        awk -v overlay="$overlay" '
            BEGIN {
                while ((getline l < overlay) > 0) {
                    if (match(l, /^[A-Za-z0-9_]+=/)) {
                        k = substr(l, 1, RLENGTH - 1)
                        ov[k] = l
                    }
                }
            }
            NR == 1 { next }
            {
                if (match($0, /^[A-Za-z0-9_]+=/)) {
                    k = substr($0, 1, RLENGTH - 1)
                    if (k in ov) { print ov[k]; next }
                }
                print
            }
        ' "$ROOT/$UPSTREAM_ENV_REL"
    } >"$tmp"
    cat "$tmp" >"$ROOT/$rel"
}

sync_dir_apiserver_env() {
    local tag body="$TMP_DIR/upstream-body" rel
    tag="$(upstream_env_tag)"
    if [[ "$tag" != "$DIRCTL_VERSION" ]]; then
        if [[ "$MODE" == "check" ]]; then
            STALE+=("$UPSTREAM_ENV_REL names ${tag:-no version}, but the pin is $DIRCTL_VERSION")
            return 0
        fi
        if [[ -n "${DIR_APISERVER_ENV_UPSTREAM:-}" ]]; then
            cat "$DIR_APISERVER_ENV_UPSTREAM" >"$body"
        else
            curl -fsSL "https://raw.githubusercontent.com/agntcy/dir/${DIRCTL_VERSION}/install/docker/apiserver.env" >"$body" ||
                die "could not download install/docker/apiserver.env of agntcy/dir ${DIRCTL_VERSION}"
        fi
        mkdir -p "$(dirname "$ROOT/$UPSTREAM_ENV_REL")"
        {
            echo "# Upstream agntcy/dir ${DIRCTL_VERSION} install/docker/apiserver.env, unmodified below. Regenerated by task versions:sync."
            cat "$body"
        } >"$ROOT/$UPSTREAM_ENV_REL"
    fi
    for rel in "${DIR_ENV_RELS[@]}"; do
        write_apiserver_env "$rel"
    done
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

sync_dir_mcp() {
    local rel compose_digest
    resolve_digest "${DIR_MCP_IMAGE_DIGEST:-}" "$DIR_MCP_VERSION" "$DIR_MCP_IMAGE_REL" "$DIR_MCP_REPOSITORY" "$DIR_MCP_VERSION"
    compose_digest="$DIGEST"
    if [[ -n "$DIGEST" ]]; then
        write_record "$DIR_MCP_IMAGE_REL" "${DIR_MCP_REPOSITORY}:<version>" "$DIR_MCP_VERSION" "$DIGEST"
        rewrite_from_digest "$DIR_MCP_DOCKERFILE_REL" "${DIR_MCP_REPOSITORY}:" "$DIGEST"
    else
        # Check mode with a stale or missing record: the fresh digest cannot
        # be known offline, but the version in the tag can. Build the compose
        # files with the recorded digest (or a placeholder) so that they
        # still differ from the committed ones, and are named, whenever the
        # tag is stale.
        compose_digest="${RECORD_DIGEST:-sha256:0000000000000000000000000000000000000000000000000000000000000000}"
    fi
    for rel in "${DIR_MCP_COMPOSE_RELS[@]}"; do
        rewrite_compose_image "$rel" "${DIR_MCP_REPOSITORY}:" "$DIR_MCP_VERSION" "$compose_digest"
    done
    rewrite_arg_default "$DIR_MCP_DOCKERFILE_REL" DIR_MCP_VERSION "$DIR_MCP_VERSION"
}

# resolve_dirctl_image <override> <record> <repository>
# Resolves the digest of <repository>:DIRCTL_VERSION. Writes the record when
# the digest is known, and sets IMAGE_DIGEST to the digest to put on the image
# lines: the known one, or in check mode the recorded one (or a placeholder),
# so that a stale tag is still named.
resolve_dirctl_image() {
    local override="$1" record="$2" repo="$3"
    resolve_digest "$override" "$DIRCTL_VERSION" "$record" "$repo" "$DIRCTL_VERSION"
    if [[ -n "$DIGEST" ]]; then
        write_record "$record" "${repo}:<version>" "$DIRCTL_VERSION" "$DIGEST"
        IMAGE_DIGEST="$DIGEST"
    else
        IMAGE_DIGEST="${RECORD_DIGEST:-sha256:0000000000000000000000000000000000000000000000000000000000000000}"
    fi
}

sync_dirctl() {
    local rel
    resolve_dirctl_image "${DIR_CTL_IMAGE_DIGEST:-}" "$DIR_CTL_IMAGE_REL" "$DIR_CTL_REPOSITORY"
    rewrite_from_tag_digest "$DIR_MCP_DOCKERFILE_REL" "${DIR_CTL_REPOSITORY}:" "$DIRCTL_VERSION" "$IMAGE_DIGEST"
    resolve_dirctl_image "${DIR_APISERVER_IMAGE_DIGEST:-}" "$DIR_APISERVER_IMAGE_REL" "$DIR_APISERVER_REPOSITORY"
    for rel in "${DIR_APISERVER_COMPOSE_RELS[@]}"; do
        rewrite_compose_image "$rel" "${DIR_APISERVER_REPOSITORY}:" "$DIRCTL_VERSION" "$IMAGE_DIGEST"
    done
    for rel in "${DIRCTL_TOKEN_RELS[@]}"; do
        rewrite_dirctl_tokens "$rel"
    done
    sync_dir_apiserver_env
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
    validate_dir_mcp_version
    validate_dirctl_version
    before="$(snapshot)"
    sync_node
    sync_uv
    sync_dir_mcp
    sync_dirctl
    after="$(snapshot)"
    if [[ "$before" == "$after" ]]; then
        echo "node, uv, dir-mcp and dirctl consumers already match $NODE_VERSION, $UV_VERSION, $DIR_MCP_VERSION and $DIRCTL_VERSION" >&2
    else
        echo "updated node consumers to $NODE_VERSION, the uv image to $UV_VERSION, the dir-mcp image to $DIR_MCP_VERSION and the Directory consumers to $DIRCTL_VERSION" >&2
    fi
}

# Builds what a sync would write in a temp copy, with no network, and
# compares it with the committed files.
run_check() {
    local rel differs=0 message
    validate_dir_mcp_version
    validate_dirctl_version
    ROOT="$TMP_DIR/tree"
    for rel in "${ALL_RELS[@]}" "${INPUT_RELS[@]}"; do
        if [[ -f "$REPO_ROOT/$rel" ]]; then
            mkdir -p "$(dirname "$ROOT/$rel")"
            cp -p "$REPO_ROOT/$rel" "$ROOT/$rel"
        fi
    done
    sync_node
    sync_uv
    sync_dir_mcp
    sync_dirctl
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
    echo "node, uv, dir-mcp and dirctl consumers match $NODE_VERSION, $UV_VERSION, $DIR_MCP_VERSION and $DIRCTL_VERSION" >&2
}

if [[ "$MODE" == "check" ]]; then
    run_check
else
    run_sync
fi
