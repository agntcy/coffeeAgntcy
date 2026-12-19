#!/usr/bin/env bash
# Loads the images that build_images.bash built into the nodes of the kind
# cluster of a role, with no registry: each image is saved for the platform of
# the docker daemon and imported into the containerd of every node. (`kind load
# docker-image` fails with "content digest not found" for the multi-platform
# indexes that the containerd image store of Docker holds, and a registry on
# the host cannot be reached by the daemon of Docker Desktop.)
#
# Usage: load_images.bash [--role R] [--images a,b] [--tag T] [--remove-images]
#   --role           the role of the cluster and of the images (default lungo)
#   --images         load these images instead of the images of the role
#   --tag            the tag (default kind-<namespace>)
#   --remove-images  remove the images from the host once they are loaded: the
#                    node holds its own copy, and the disk of the Docker VM
#                    (and of a CI runner) holds only a few roles at once
# Exit codes: 0 loaded, 1 an image is missing, the cluster does not exist or a
# load failed, 2 usage error.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=scripts/lib/clone_namespace.sh
source "$REPO_ROOT/scripts/lib/clone_namespace.sh"
# shellcheck source=scripts/kind/lib.sh
source "$SCRIPT_DIR/lib.sh"
# shellcheck source=scripts/kind/groups.sh
source "$SCRIPT_DIR/groups.sh"

usage() {
    sed -n '2,/^set -uo/p' "${BASH_SOURCE[0]}" | sed '$d' | sed 's/^# \{0,1\}//' >&2
}

role="lungo"
image_list=""
tag=""
remove_images=0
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
        --remove-images)
            remove_images=1
            shift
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
kind_names "$NAMESPACE" "$role"

tool() {
    if [[ -x "$REPO_ROOT/.tools/bin/$1" ]]; then
        printf '%s' "$REPO_ROOT/.tools/bin/$1"
    elif command -v "$1" >/dev/null 2>&1; then
        command -v "$1"
    else
        echo "error: $1 not found - run ./scripts/setup.sh (or 'task setup') first." >&2
        return 1
    fi
}
KIND="$(tool kind)" || exit 2
DOCKER="$(tool docker)" || exit 2

if ! grep -qx "$KIND_CLUSTER" < <("$KIND" get clusters 2>/dev/null); then
    echo "error: cluster $KIND_CLUSTER does not exist; run cluster.bash up --role $role first" >&2
    exit 1
fi

case "$("$DOCKER" info --format '{{.Architecture}}')" in
    x86_64 | amd64) platform="linux/amd64" ;;
    aarch64 | arm64) platform="linux/arm64" ;;
    *)
        echo "error: unsupported architecture of the docker daemon" >&2
        exit 1
        ;;
esac

for image in $images; do
    if ! "$DOCKER" image inspect "$(kind_image_ref "$image" "$tag")" >/dev/null 2>&1; then
        echo "error: image $(kind_image_ref "$image" "$tag") does not exist; run build_images.bash first" >&2
        exit 1
    fi
done

mapfile -t nodes < <("$KIND" get nodes --name "$KIND_CLUSTER")
for image in $images; do
    ref="$(kind_image_ref "$image" "$tag")"
    for node in "${nodes[@]}"; do
        echo "loading $ref into $node"
        if ! "$DOCKER" save --platform "$platform" "$ref" |
            "$DOCKER" exec -i --privileged "$node" ctr --namespace=k8s.io images import --digests --snapshotter=overlayfs - >/dev/null; then
            echo "error: loading $ref into $node failed" >&2
            exit 1
        fi
    done
done
if [[ "$remove_images" -eq 1 ]]; then
    for image in $images; do
        "$DOCKER" image rm "$(kind_image_ref "$image" "$tag")" >/dev/null ||
            echo "warning: could not remove $(kind_image_ref "$image" "$tag") from the host" >&2
    done
fi
echo "loaded: $images (tag $tag)"
