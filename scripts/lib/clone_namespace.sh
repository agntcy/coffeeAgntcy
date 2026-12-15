#!/usr/bin/env bash
# The namespace of a clone: the one value every resource that a clone creates
# outside its own directory (a kind cluster, containers, networks, images) is
# named from, so several clones of this repository run on one machine at once
# without touching each other's resources. Source this file and call
# `clone_namespace [--max N]`.
#
# The first match wins:
#   1. $CLONE_NAMESPACE, which must match ^[a-z0-9][a-z0-9-]{0,18}$,
#   2. the directory name of a tracked clone (<repository>-<number>-<slug> or
#      a bare <number>-<slug>),
#   3. the branch name followed by a hash of it,
#   4. the directory name followed by a hash of its absolute path.
# A name is lowercased and reduced to [a-z0-9-]; a name that had to change
# keeps a hash of the original, so two different names cannot become equal.
# --max N (at least 8) cuts a longer namespace and appends a hash of the whole
# one; N counts the namespace only, the caller subtracts the prefix, role and
# run suffix of the final resource name.

CLONE_NAMESPACE_PATTERN='^[a-z0-9][a-z0-9-]{0,18}$'

# First six hex digits of the SHA-256 of the text.
clone_namespace_hash() {
    local digest
    if command -v sha256sum >/dev/null 2>&1; then
        digest="$(printf '%s' "$1" | sha256sum)"
    else
        digest="$(printf '%s' "$1" | shasum -a 256)"
    fi
    printf '%s' "${digest:0:6}"
}

# The name lowercased, every character outside [a-z0-9] a hyphen, runs of
# hyphens collapsed, edge hyphens dropped; x when nothing is left.
clone_namespace_normalize() {
    local normalized
    normalized="$(printf '%s' "$1" | LC_ALL=C tr '[:upper:]' '[:lower:]' | LC_ALL=C tr -c 'a-z0-9' '-' | LC_ALL=C tr -s '-')"
    normalized="${normalized#-}"
    normalized="${normalized%-}"
    printf '%s' "${normalized:-x}"
}

# The normalized name, with a hash of the original when it changed or when the
# second argument is "always".
clone_namespace_sanitize() {
    local normalized
    normalized="$(clone_namespace_normalize "$1")"
    if [[ "$normalized" == "$1" && "${2:-}" != "always" ]]; then
        printf '%s' "$normalized"
    else
        printf '%s-%s' "$normalized" "$(clone_namespace_hash "$1")"
    fi
}

# clone_namespace_resolve <directory> <branch>
clone_namespace_resolve() {
    if [[ -n "${CLONE_NAMESPACE:-}" ]]; then
        if [[ ! "$CLONE_NAMESPACE" =~ $CLONE_NAMESPACE_PATTERN ]]; then
            echo "clone_namespace: CLONE_NAMESPACE must match $CLONE_NAMESPACE_PATTERN" >&2
            return 1
        fi
        printf '%s' "$CLONE_NAMESPACE"
        return 0
    fi
    local directory="$1" branch="$2" name
    while [[ "${#directory}" -gt 1 && "$directory" == */ ]]; do
        directory="${directory%/}"
    done
    name="${directory##*/}"
    [[ -n "$name" ]] || name="root"
    if [[ "$name" =~ ^([0-9]+|.+-[0-9]+)-.+ ]]; then
        clone_namespace_sanitize "$name"
    elif [[ -n "$branch" ]]; then
        clone_namespace_sanitize "$branch" always
    else
        printf '%s-%s' "$(clone_namespace_normalize "$name")" "$(clone_namespace_hash "$directory")"
    fi
}

# clone_namespace_fit <namespace> <max>
clone_namespace_fit() {
    local namespace="$1" max="$2" cut
    if [[ "${#namespace}" -le "$max" ]]; then
        printf '%s' "$namespace"
        return 0
    fi
    cut="${namespace:0:$((max - 7))}"
    while [[ "$cut" == *- ]]; do
        cut="${cut%?}"
    done
    printf '%s-%s' "$cut" "$(clone_namespace_hash "$namespace")"
}

# clone_namespace [--max N]: the namespace of the repository that contains the
# current directory.
clone_namespace() {
    local max=""
    if [[ "${1:-}" == "--max" ]]; then
        max="${2:-}"
        if [[ ! "$max" =~ ^[0-9]+$ || "$max" -lt 8 ]]; then
            echo "clone_namespace: --max must be a number of at least 8" >&2
            return 1
        fi
    fi
    local directory branch namespace
    directory="$(git rev-parse --show-toplevel 2>/dev/null)" || directory="$PWD"
    directory="$(CDPATH='' cd -P -- "$directory" && pwd -P)"
    branch="$(git -C "$directory" symbolic-ref --short -q HEAD 2>/dev/null || true)"
    namespace="$(clone_namespace_resolve "$directory" "$branch")" || return 1
    if [[ -n "$max" ]]; then
        namespace="$(clone_namespace_fit "$namespace" "$max")"
    fi
    printf '%s\n' "$namespace"
}
