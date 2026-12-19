#!/usr/bin/env bash
# Builds the images of a role of the kind cluster tests from the working tree,
# one after the other (so BuildKit reuses the layers the images share), the way
# CI builds them: the Dockerfile, the target and the build arguments of each
# image are read from the matrix of .github/workflows/docker-build-push.yaml,
# the one place that defines them. Each image is tagged
# ghcr.io/agntcy/coffee-agntcy/<image>:<tag> for the platform of the docker
# daemon and labelled with the namespace of the clone.
#
# Usage: build_images.bash [--role R] [--images a,b] [--tag T]
#   --role    one of the roles of cluster.bash (default lungo, every image)
#   --images  build these images instead of the images of the role
#   --tag     the tag (default kind-<namespace>)
# Exit codes: 0 built, 1 a build failed, 2 usage error. Load the images into a
# cluster with load_images.bash.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=scripts/lib/clone_namespace.sh
source "$REPO_ROOT/scripts/lib/clone_namespace.sh"
# shellcheck source=scripts/kind/lib.sh
source "$SCRIPT_DIR/lib.sh"
# shellcheck source=scripts/kind/groups.sh
source "$SCRIPT_DIR/groups.sh"

WORKFLOW="$REPO_ROOT/.github/workflows/docker-build-push.yaml"

usage() {
    sed -n '2,/^set -uo/p' "${BASH_SOURCE[0]}" | sed '$d' | sed 's/^# \{0,1\}//' >&2
}

role="lungo"
image_list=""
tag=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --role)
            role="${2:-}"
            shift 2 || true
            ;;
        --images)
            image_list="${2:-}"
            shift 2 || true
            ;;
        --tag)
            tag="${2:-}"
            shift 2 || true
            ;;
        *)
            echo "error: unknown option '$1'" >&2
            usage
            exit 2
            ;;
    esac
done

if ! images="$(kind_role_images "$role")"; then
    echo "error: unknown role '$role'" >&2
    usage
    exit 2
fi
[[ -n "$image_list" ]] && images="${image_list//,/ }"

NAMESPACE="$(cd "$REPO_ROOT" && clone_namespace)" || exit 2
[[ -n "$tag" ]] || tag="$(kind_image_tag "$NAMESPACE")"

if [[ -x "$REPO_ROOT/.tools/bin/docker" ]]; then
    DOCKER="$REPO_ROOT/.tools/bin/docker"
elif command -v docker >/dev/null 2>&1; then
    DOCKER="$(command -v docker)"
else
    echo "error: docker not found" >&2
    exit 2
fi

# Prints "dockerfile=<path>", "target=<stage>" (empty for the last stage) and
# one "arg=<KEY=value>" per build argument of the image from the workflow's
# matrix of docker-build-lungo and docker-build-recruiter. Prints nothing for
# an image the workflow does not build.
matrix_entry() {
    awk -v want="$1" '
        /^  docker-build-(lungo|recruiter):$/ { in_job = 1; next }
        /^  [a-z][a-z-]*:$/ { in_job = 0 }
        !in_job { next }
        /^          - name: / { current = $3; in_args = 0; next }
        current != want { next }
        /^            dockerfile: / { print "dockerfile=" $2; in_args = 0; next }
        /^            target: / { t = $2; gsub(/"/, "", t); print "target=" t; in_args = 0; next }
        /^            extra_build_args: \|/ { in_args = 1; next }
        in_args && /^              [A-Za-z_]+=/ { line = $0; sub(/^ +/, "", line); print "arg=" line; next }
        { in_args = 0 }
    ' "$WORKFLOW"
}

for image in $images; do
    if [[ -z "$(matrix_entry "$image")" ]]; then
        echo "error: $WORKFLOW does not build an image named '$image'" >&2
        exit 2
    fi
done

case "$("$DOCKER" info --format '{{.Architecture}}')" in
    x86_64 | amd64) platform="linux/amd64" ;;
    aarch64 | arm64) platform="linux/arm64" ;;
    *)
        echo "error: unsupported architecture of the docker daemon" >&2
        exit 1
        ;;
esac

cd "$REPO_ROOT" || exit 2
for image in $images; do
    ref="$(kind_image_ref "$image" "$tag")"
    dockerfile=""
    target=""
    build_args=()
    while IFS= read -r line; do
        case "$line" in
            dockerfile=*) dockerfile="${line#dockerfile=}" ;;
            target=*) target="${line#target=}" ;;
            arg=*) build_args+=(--build-arg "${line#arg=}") ;;
        esac
    done < <(matrix_entry "$image")
    command=("$DOCKER" build --platform "$platform" -f "$dockerfile")
    [[ -n "$target" ]] && command+=(--target "$target")
    command+=("${build_args[@]}" --build-arg "BUILD_VERSION=$tag" --build-arg "IMAGE_TAG=$tag" --build-arg "BUILD_SOURCE=kind-test"
        --label "$KIND_LABEL_KEY=$NAMESPACE" -t "$ref" .)
    echo "building $ref"
    if ! "${command[@]}"; then
        echo "error: building $image failed" >&2
        exit 1
    fi
done
echo "built: $images (tag $tag)"
