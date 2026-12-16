#!/usr/bin/env bash
# test-exempt: a helper that the bats tests of scripts/kind/ load, exercised by every one of them
# Stubs of docker and kind for the tests of the scripts in scripts/kind/:
# a directory of state files stands in for the resources, every call is
# logged to $STUB_STATE/calls.log, and nothing touches a real daemon.
#
# Usage, inside a .bats file: load 'stubs.bash', then call stubs_install.

stubs_install() {
    STUB_STATE="$BATS_TEST_TMPDIR/stub-state"
    STUB_BIN="$BATS_TEST_TMPDIR/stub-bin"
    mkdir -p "$STUB_STATE/networks" "$STUB_STATE/containers" "$STUB_STATE/clusters" "$STUB_BIN"
    export STUB_STATE
    cat >"$STUB_BIN/docker" <<'EOS'
#!/usr/bin/env bash
echo "docker $*" >>"$STUB_STATE/calls.log"
case "$1 $2" in
    "network inspect")
        name="${*: -1}"
        [[ -e "$STUB_STATE/networks/$name" ]] || exit 1
        if [[ "$*" == *"-f"* ]]; then cat "$STUB_STATE/networks/$name"; fi
        ;;
    "network create")
        name="${*: -1}"
        label=""
        for arg in "$@"; do [[ "$arg" == --label=* ]] && label="${arg#--label=*=}"; done
        printf '%s\n' "$label" >"$STUB_STATE/networks/$name"
        ;;
    "network rm") rm -f "$STUB_STATE/networks/$3" ;;
    "network ls")
        for f in "$STUB_STATE"/networks/*; do [[ -e "$f" ]] && echo "$(basename "$f") $(cat "$f")"; done
        exit 0
        ;;
    "container inspect")
        name="${*: -1}"
        [[ -e "$STUB_STATE/containers/$name" ]] || exit 1
        if [[ "$*" == *"-f"* ]]; then cat "$STUB_STATE/containers/$name"; fi
        ;;
    "container rm") rm -f "$STUB_STATE/containers/${*: -1}" ;;
    "container ls")
        for f in "$STUB_STATE"/containers/*; do [[ -e "$f" ]] && echo "$(basename "$f") $(cat "$f")"; done
        exit 0
        ;;
    "container port") echo "127.0.0.1:5999" ;;
    "run -d")
        name=""
        label=""
        prev=""
        for arg in "$@"; do
            [[ "$prev" == "--name" ]] && name="$arg"
            [[ "$arg" == --label=* ]] && label="${arg#--label=*=}"
            prev="$arg"
        done
        [[ -e "$STUB_STATE/fail-run" ]] && { echo "stub: run failed" >&2; exit 1; }
        printf '%s\n' "$label" >"$STUB_STATE/containers/$name"
        echo "fakeid"
        ;;
    "build "*)
        [[ -e "$STUB_STATE/fail-build" ]] && { echo "stub: build failed" >&2; exit 1; }
        exit 0
        ;;
    "info --format") echo "aarch64" ;;
    "save "*) echo "image-bytes" ;;
    "image inspect")
        [[ -e "$STUB_STATE/missing-image" ]] && exit 1
        exit 0
        ;;
    "image ls") cat "$STUB_STATE/images" 2>/dev/null || true ;;
    "image rm") echo "$3" >>"$STUB_STATE/removed-images" ;;
    "logs "*)
        [[ -e "$STUB_STATE/fail-proxy" ]] && { echo "Traceback: stub proxy crashed"; exit 0; }
        echo "replaying 3 recorded requests (modal)"; echo "serving http://0.0.0.0:8080/v1/forecast"
        ;;
    "exec "*) cat >/dev/null; exit 0 ;;
    *) echo "stub docker: unexpected: $*" >&2; exit 1 ;;
esac
EOS
    cat >"$STUB_BIN/kind" <<'EOS'
#!/usr/bin/env bash
echo "kind $*" >>"$STUB_STATE/calls.log"
case "$1 $2" in
    "get clusters")
        found=0
        for f in "$STUB_STATE"/clusters/*; do [[ -e "$f" ]] && { basename "$f"; found=1; }; done
        [[ "$found" == 1 ]] || echo "No kind clusters found." >&2
        ;;
    "get nodes") echo "$4-control-plane" ;;
    "create cluster")
        [[ -e "$STUB_STATE/fail-create" ]] && { echo "stub: create failed" >&2; exit 1; }
        name=""
        kubeconfig=""
        prev=""
        for arg in "$@"; do
            [[ "$prev" == "--name" ]] && name="$arg"
            [[ "$prev" == "--kubeconfig" ]] && kubeconfig="$arg"
            [[ "$prev" == "--config" ]] && cp "$arg" "$STUB_STATE/kind-config.yaml"
            prev="$arg"
        done
        echo "network=${KIND_EXPERIMENTAL_DOCKER_NETWORK:-}" >"$STUB_STATE/clusters/$name"
        mkdir -p "$(dirname "$kubeconfig")"
        echo "kubeconfig of $name" >"$kubeconfig"
        ;;
    "delete cluster")
        name=""
        prev=""
        for arg in "$@"; do
            [[ "$prev" == "--name" ]] && name="$arg"
            prev="$arg"
        done
        rm -f "$STUB_STATE/clusters/$name"
        ;;
    *) echo "stub kind: unexpected: $*" >&2; exit 1 ;;
esac
EOS
    chmod +x "$STUB_BIN/docker" "$STUB_BIN/kind"
    export PATH="$STUB_BIN:$PATH"
}
