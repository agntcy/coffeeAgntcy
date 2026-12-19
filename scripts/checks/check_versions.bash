#!/usr/bin/env bash
# Fails when any pin in scripts/lib/versions.sh has a second copy: a
# literal Node, uv, or Helm install, a derived copy of the Node, uv or
# dir-mcp pin that is out of date, an npm lockfile version or an OpenSpec
# skill stamp that disagrees, an install of a setup.sh-only tool outside
# scripts/setup.sh, a compose or workflow build that passes NODE_VERSION,
# UV_VERSION or DIR_MCP_VERSION as a build arg, a doc that names a versioned
# dir-mcp image tag, or a scripts/lib/checksums.txt that does not hold
# exactly one checksum per archive URL the pins produce.
#
# One function per versions.sh pin. Node, uv, dir-mcp, Helm, the npm tools,
# the OpenSpec skill stamps, and the tools that are installed only by
# setup.sh. The derived copies of the Node, uv and dir-mcp pins (the
# Dockerfile ARG defaults and their marker lines, the image digests and
# records, the compose image lines, the engines.node floors, and the doc
# sentences) are owned by scripts/tools/sync_versions.bash.
# check_synced runs its offline --check mode instead of repeating that
# logic here, so the writer and the checker cannot disagree.
#
# Usage: scripts/checks/check_versions.bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
cd "$REPO_ROOT"

# shellcheck source=scripts/lib/versions.sh
source "$REPO_ROOT/scripts/lib/versions.sh"

SYNC_GENERATOR="scripts/tools/sync_versions.bash"
HELM_WORKFLOW=".github/workflows/helm-package-reusable.yaml"
NPM_LOCK="scripts/lib/npm-tools/package-lock.json"
# The text a Dockerfile writes. Not a shell expansion. shellcheck disable
# applies to the next command.
# shellcheck disable=SC2016
NODE_EXPANSION='${NODE_VERSION}'
# The comment the generator writes above each managed ARG default.
ARG_MARKER='# managed by task versions:sync'

failed=0

report() {
    echo "$*" >&2
    failed=1
}

# Prints every line of a file except full-line comments. Inline comments
# stay: stripping from # on would break ${HELM_VERSION#v}. A whole-file
# grep goes through this, so a comment cannot satisfy or trip a check.
active_lines() {
    grep -Ev '^[[:space:]]*#' "$1" || true
}

# has_active <file> <grep flag letters> <pattern>: succeeds when a
# non-comment line of the file matches. The text goes through a variable,
# not a pipe, because grep -q closing early would fail a pipefail pipeline.
has_active() {
    local file="$1" flags="$2" pattern="$3" text
    text="$(active_lines "$file")"
    grep -q"$flags" -- "$pattern" <<<"$text"
}

# check_action_version_input <file> <action> <input key> <VAR> <label> [forbidden key]
# Every step that uses <action> in the workflow file must pass its <key>
# input as ${{ env.VAR }} or ${{ steps.X.outputs.Y }}. A missing input, a
# literal, any other expression, or the forbidden key (for example
# node-version-file) fails. Steps are buffered, so an inline flow mapping,
# a with: block before uses:, and a quoted action all count. Comment lines
# are skipped and the action name is matched without regard to case.
check_action_version_input() {
    local file="$1" action="$2" key="$3" var="$4" label="$5" forbid="${6:-}" msg
    while IFS= read -r msg; do
        [[ -n "$msg" ]] && report "$msg"
    done < <(awk -v action="$action" -v key="$key" -v var="$var" -v label="$label" -v forbid="$forbid" -v q="'" '
        BEGIN {
            allowed = "^\\$\\{\\{[[:space:]]*(steps\\.[A-Za-z0-9_-]+\\.outputs\\.[A-Za-z0-9_-]+|env\\." var ")[[:space:]]*\\}\\}"
            literal = "^[\"" q "]?v?[0-9]"
            keyre = "(^|[^A-Za-z0-9_-])" key ":[[:space:]]*"
            usesre = "uses:[[:space:]]*[\"" q "]?" tolower(action) "@"
            step_indent = -1
        }
        function flush_step() {
            if (has_action) {
                if (has_forbid) {
                    print FILENAME " uses " forbid " for " action " instead of " var ". Source scripts/lib/versions.sh and pass " var "."
                } else if (!has_key) {
                    print FILENAME " calls " action " without a " key " input. Pass " var " from scripts/lib/versions.sh."
                } else if (value !~ allowed) {
                    if (value ~ literal) {
                        print FILENAME " sets " label " to a literal. Source scripts/lib/versions.sh and pass " var "."
                    } else {
                        print FILENAME " sets " label " to something other than " var ". Source scripts/lib/versions.sh and pass " var "."
                    }
                }
            }
            has_action = 0; has_key = 0; has_forbid = 0; value = ""; step_indent = -1
        }
        /^[[:space:]]*#/ || /^[[:space:]]*$/ { next }
        {
            match($0, /^[[:space:]]*/)
            indent = RLENGTH
            if ($0 ~ /^[[:space:]]*-[[:space:]]/ && (step_indent < 0 || indent <= step_indent)) {
                flush_step()
                step_indent = indent
            } else if (step_indent >= 0 && indent <= step_indent) {
                flush_step()
            }
            if (step_indent >= 0) {
                if (tolower($0) ~ usesre) has_action = 1
                if (forbid != "" && index($0, forbid ":") > 0) has_forbid = 1
                if (match($0, keyre)) {
                    has_key = 1
                    value = substr($0, RSTART + RLENGTH)
                }
            }
        }
        END { flush_step() }
    ' "$file")
}

# Runs the generator's offline --check mode and reports each line it
# prints. It covers every derived copy of the Node, uv and dir-mcp pins: the
# Dockerfile ARG defaults and marker lines, the digest records and the
# @sha256: pins, the compose image lines, the engines.node floors, and the
# doc sentences.
check_synced() {
    local out line
    if [[ ! -x "$SYNC_GENERATOR" ]]; then
        report "$SYNC_GENERATOR is missing or not executable"
        return 0
    fi
    if ! out="$("$SYNC_GENERATOR" --check 2>&1)"; then
        while IFS= read -r line; do
            [[ -n "$line" ]] && report "$line"
        done <<<"$out"
    fi
}

check_workflows() {
    local file line
    [[ -d .github/workflows ]] || {
        report ".github/workflows is missing"
        return 0
    }
    while IFS= read -r file; do
        [[ -n "$file" ]] || continue
        if has_active "$file" E '(node-version:|uses:[[:space:]]*["'\'']?[Aa]ctions/setup-node@)'; then
            check_action_version_input "$file" actions/setup-node node-version NODE_VERSION node-version node-version-file
            if ! has_active "$file" F 'scripts/lib/versions.sh'; then
                report "$file sets node-version without sourcing scripts/lib/versions.sh"
            fi
            if ! has_active "$file" F 'NODE_VERSION'; then
                report "$file sets node-version without reading NODE_VERSION"
            fi
        fi
        # A version manager at a literal version is a second Node install.
        if has_active "$file" E '(^|[^A-Za-z0-9_-])(nvm|fnm|asdf|volta)[[:space:]]+(install|use)[[:space:]]+(node[[:space:]@]+)?["'\'']?v?[0-9]'; then
            report "$file installs Node through a version manager at a literal version. Read NODE_VERSION from scripts/lib/versions.sh."
        fi
    done < <(find .github/workflows -type f \( -name '*.yml' -o -name '*.yaml' \) -not -path '*/node_modules/*' | sort)
}

# Every node image must take its tag from ${NODE_VERSION}, never a
# numeric tag. The UI image must exist. Its digest and the ARG default
# behind ${NODE_VERSION} are derived copies, checked by check_synced.
check_images() {
    local file line found
    # FROM may carry flags (--platform=...) and a registry prefix, and a
    # compose image: line may be quoted.
    local node_image_re='^[[:space:]]*([Ff][Rr][Oo][Mm][[:space:]]+(--[^[:space:]]+[[:space:]]+)*|image:[[:space:]]*["'\'']?)(docker\.io/)?(library/)?node[:@]'
    while IFS= read -r file; do
        [[ -n "$file" ]] || continue
        found=0
        while IFS= read -r line || [[ -n "$line" ]]; do
            [[ "$line" =~ $node_image_re ]] || continue
            found=1
            if [[ "$line" =~ node:[0-9] ]]; then
                report "$file pins a numeric node image tag. Use ${NODE_EXPANSION} from scripts/lib/versions.sh."
            elif [[ "$line" != *"$NODE_EXPANSION"* ]]; then
                report "$file has a node image that does not use ${NODE_EXPANSION}"
            fi
        done <"$file"
        if [[ "${file#./}" == "docker/Dockerfile.ui" && "$found" -eq 0 ]]; then
            report "docker/Dockerfile.ui does not install node from NODE_VERSION"
        fi
    done < <(find . -type f \( -name 'Dockerfile' -o -name 'Dockerfile.*' -o -name '*.Dockerfile' -o -name 'docker-compose*.yml' -o -name 'docker-compose*.yaml' -o -name 'compose.yml' -o -name 'compose.yaml' \) -not -path '*/.git/*' -not -path '*/node_modules/*' -not -path '*/.tools/*' | sort)
}

# A compose build or a workflow build step must not pass NODE_VERSION,
# UV_VERSION or DIR_MCP_VERSION. The Dockerfile ARG default is the version, and a build arg
# would be a second copy of it. In a compose file a block starts at
# build:. In a workflow it starts at build-args: (docker/build-push-action)
# or extra_build_args: (a caller of the reusable build), never at build:,
# because that is a common job name. A block runs while lines are indented
# deeper. The pin may be a map entry, a list item, quoted, or bare. Each
# block is read on its own, and the message names the line that opens it.
check_build_args() {
    local file msg keys
    while IFS= read -r file; do
        [[ -n "$file" ]] || continue
        case "$file" in
            ./.github/*) keys='build-args|extra_build_args' ;;
            *) keys='build' ;;
        esac
        while IFS= read -r msg; do
            [[ -n "$msg" ]] && report "$msg"
        done < <(awk -v keys="$keys" '
            function flush_block() { in_block = 0 }
            /^[[:space:]]*#/ || /^[[:space:]]*$/ { next }
            {
                match($0, /^[[:space:]]*/)
                indent = RLENGTH
                if (in_block && indent <= block_indent) flush_block()
                opens = ($0 ~ ("^[[:space:]-]*(" keys "):"))
                if (opens && !in_block) {
                    in_block = 1; block_indent = indent; block_line = NR; block_key = $0
                    sub(/^[[:space:]-]*/, "", block_key); sub(/:.*/, "", block_key)
                }
                if ((in_block || opens) && $0 ~ /(^|[^A-Za-z0-9_])(NODE|UV|DIR_MCP)_VERSION([^A-Za-z0-9_]|$)/) {
                    match($0, /(NODE|UV|DIR_MCP)_VERSION/)
                    print FILENAME ":" block_line " " block_key " passes " substr($0, RSTART, RLENGTH) " as a build arg. Remove it: the Dockerfile default is generated by task versions:sync."
                    in_block = 0
                }
            }
        ' "$file")
    done < <(find . -type f \( -name 'docker-compose*.yml' -o -name 'docker-compose*.yaml' -o -name 'compose.yml' -o -name 'compose.yaml' -o -path './.github/workflows/*.yml' -o -path './.github/workflows/*.yaml' -o -path './.github/actions/*.yml' -o -path './.github/actions/*.yaml' \) -not -path '*/.git/*' -not -path '*/node_modules/*' -not -path '*/.tools/*' | sort)
}

check_setup() {
    local setup="scripts/setup.sh"
    if [[ ! -f "$setup" ]]; then
        report "$setup is missing"
        return 0
    fi
    # shellcheck disable=SC2016
    if ! has_active "$setup" F '$NODE_VERSION' && ! has_active "$setup" F '${NODE_VERSION}'; then
        report "$setup no longer installs Node from NODE_VERSION"
    fi
    if has_active "$setup" E 'node-v[0-9]'; then
        report "$setup hardcodes a node-v<version> directory"
    fi
}

# Node: the tag in every node image, setup-node, the local install, and
# the build args are checked here. The record, the digest, the ARG
# default, the engines floors and the docs are derived copies, checked
# by check_synced.
check_node() {
    check_workflows
    check_images
    check_setup
}

# shellcheck disable=SC2016
UV_EXPANSION='${UV_VERSION}'

# uv: the Python agent image must take its tag from ${UV_VERSION}. The
# record, the digest and the ARG default are checked by check_synced.
check_uv() {
    local file="docker/Dockerfile.python-agent" line found=0
    if [[ ! -f "$file" ]]; then
        report "$file is missing"
        return 0
    fi
    while IFS= read -r line || [[ -n "$line" ]]; do
        [[ "$line" =~ ^[[:space:]]*FROM[[:space:]]+astral/uv: ]] || continue
        found=1
        if [[ "$line" =~ uv:[0-9] ]]; then
            report "$file pins a numeric uv image tag. Use ${UV_EXPANSION} from scripts/lib/versions.sh."
        elif [[ "$line" != *"$UV_EXPANSION"* ]]; then
            report "$file has a uv image that does not use ${UV_EXPANSION}"
        fi
    done <"$file"
    if [[ "$found" -eq 0 ]]; then
        report "$file does not install uv from UV_VERSION"
    fi
}

# shellcheck disable=SC2016
DIR_MCP_EXPANSION='${DIR_MCP_VERSION}'

# dir-mcp: the Python agent image must take its dir-mcp tag from
# ${DIR_MCP_VERSION}, and no doc may name a versioned dir-mcp image tag (a
# doc would be a second copy of the pin). The record, the digest, the ARG
# default and the compose image lines are checked by check_synced.
# CHANGELOG.md records released tags and is left out.
# A missing Dockerfile is reported and ends the function before the doc
# scan, the same way check_uv ends on a missing file: the check already
# fails, and the doc findings appear once the file is back.
check_dir_mcp() {
    local file="docker/Dockerfile.python-agent" line found=0 doc
    if [[ ! -f "$file" ]]; then
        report "$file is missing"
        return 0
    fi
    while IFS= read -r line || [[ -n "$line" ]]; do
        [[ "$line" =~ ^[[:space:]]*FROM[[:space:]]+ghcr\.io/agntcy/dir-mcp: ]] || continue
        found=1
        if [[ "$line" =~ dir-mcp:[0-9] ]]; then
            report "$file pins a numeric dir-mcp image tag. Use ${DIR_MCP_EXPANSION} from scripts/lib/versions.sh."
        elif [[ "$line" != *"$DIR_MCP_EXPANSION"* ]]; then
            report "$file has a dir-mcp image that does not use ${DIR_MCP_EXPANSION}"
        fi
    done <"$file"
    if [[ "$found" -eq 0 ]]; then
        report "$file does not install dir-mcp from DIR_MCP_VERSION"
    fi
    while IFS= read -r doc; do
        [[ -n "$doc" ]] || continue
        report "${doc#./} names a versioned dir-mcp image tag. Name the pinned dir-mcp image without a version: the tag is DIR_MCP_VERSION in scripts/lib/versions.sh."
    done < <(grep -rlE --include='*.md' --exclude='CHANGELOG.md' --exclude-dir=.git --exclude-dir=node_modules --exclude-dir=.tools --exclude-dir=openspec 'ghcr\.io/agntcy/dir-mcp:[0-9v]' . | sort || true)
}

# astral-sh/setup-uv installs the uv CLI that CI runs. Without a version
# input it picks its own, so every use passes UV_VERSION, either from the
# job env or from an earlier step's output, and the workflow exports it
# from versions.sh first.
check_setup_uv() {
    local file line in_step ok msg
    local version_re='version:[[:space:]]*\$\{\{[[:space:]]*(env\.UV_VERSION|steps\.[A-Za-z0-9_-]+\.outputs\.UV_VERSION)[[:space:]]*\}\}'
    msg=" sets up uv without passing UV_VERSION. Export it from scripts/lib/versions.sh and pass version: \${{ env.UV_VERSION }} or \${{ steps.<id>.outputs.UV_VERSION }}."
    while IFS= read -r file; do
        [[ -n "$file" ]] || continue
        has_active "$file" E 'uses:[[:space:]]*astral-sh/setup-uv@' || continue
        if ! has_active "$file" F "UV_VERSION=$UV_EXPANSION"; then
            report "$file uses astral-sh/setup-uv without exporting UV_VERSION from scripts/lib/versions.sh"
        fi
        in_step=0
        ok=0
        while IFS= read -r line || [[ -n "$line" ]]; do
            [[ "$line" =~ ^[[:space:]]*# ]] && continue
            if [[ "$line" =~ ^[[:space:]]*-[[:space:]] ]]; then
                if [[ "$in_step" -eq 1 && "$ok" -eq 0 ]]; then
                    report "$file$msg"
                fi
                in_step=0
            fi
            if [[ "$line" =~ uses:[[:space:]]*astral-sh/setup-uv@ ]]; then
                in_step=1
                ok=0
            fi
            if [[ "$in_step" -eq 1 && "$line" =~ $version_re ]]; then
                ok=1
            fi
        done <"$file"
        if [[ "$in_step" -eq 1 && "$ok" -eq 0 ]]; then
            report "$file$msg"
        fi
    done < <(find .github/workflows -type f \( -name '*.yml' -o -name '*.yaml' \) -not -path '*/node_modules/*' 2>/dev/null | sort)
}

check_helm() {
    if [[ ! -f "$HELM_WORKFLOW" ]]; then
        report "$HELM_WORKFLOW is missing"
        return 0
    fi
    if ! has_active "$HELM_WORKFLOW" F 'scripts/lib/versions.sh'; then
        report "$HELM_WORKFLOW does not source scripts/lib/versions.sh"
    fi
    if ! has_active "$HELM_WORKFLOW" F 'HELM_VERSION'; then
        report "$HELM_WORKFLOW does not read HELM_VERSION"
    fi
    # Only the azure/setup-helm step's version: input is the Helm pin.
    # Other actions (setup-buildx and the like) have their own version:
    # input. Every workflow is scanned, not only the Helm one.
    local file
    while IFS= read -r file; do
        [[ -n "$file" ]] || continue
        if has_active "$file" E 'HELM_VERSION[[:space:]]*[:=][[:space:]]*["'\'']?v?[0-9]'; then
            report "$file assigns HELM_VERSION a literal. Source scripts/lib/versions.sh."
        fi
        if has_active "$file" E 'uses:[[:space:]]*["'\'']?[Aa]zure/setup-helm@'; then
            check_action_version_input "$file" azure/setup-helm version HELM_VERSION "Helm version"
        fi
    done < <(find .github/workflows -type f \( -name '*.yml' -o -name '*.yaml' \) -not -path '*/node_modules/*' | sort)
}

check_npm_pins() {
    if [[ ! -f "$NPM_LOCK" ]]; then
        report "$NPM_LOCK is missing"
        return 0
    fi
    local line openspec_got="" renovate_got=""
    while IFS= read -r line || [[ -n "$line" ]]; do
        [[ "$line" == *'"node_modules/'* ]] && break
        if [[ "$line" =~ \"@fission-ai/openspec\":\ \"([^\"]+)\" ]]; then
            openspec_got="${BASH_REMATCH[1]}"
        fi
        if [[ "$line" =~ \"renovate\":\ \"([^\"]+)\" ]]; then
            renovate_got="${BASH_REMATCH[1]}"
        fi
    done <"$NPM_LOCK"
    if [[ -z "$openspec_got" ]]; then
        report "$NPM_LOCK has no root @fission-ai/openspec version"
    elif [[ "$openspec_got" != "$OPENSPEC_VERSION" ]]; then
        report "$NPM_LOCK openspec is $openspec_got, OPENSPEC_VERSION is $OPENSPEC_VERSION"
    fi
    if [[ -z "$renovate_got" ]]; then
        report "$NPM_LOCK has no root renovate version"
    elif [[ "$renovate_got" != "$RENOVATE_VERSION" ]]; then
        report "$NPM_LOCK renovate is $renovate_got, RENOVATE_VERSION is $RENOVATE_VERSION"
    fi
}

check_openspec_stamps() {
    [[ -d .agents/skills ]] || return 0
    local file line found
    while IFS= read -r file; do
        [[ -n "$file" ]] || continue
        found=0
        while IFS= read -r line || [[ -n "$line" ]]; do
            # Quoted, single-quoted, or bare. A missing stamp is reported below.
            if [[ "$line" =~ generatedBy:[[:space:]]*[\"\']?([^\"\'[:space:]]+)[\"\']? ]]; then
                found=1
                if [[ "${BASH_REMATCH[1]}" != "$OPENSPEC_VERSION" ]]; then
                    report "$file generatedBy is ${BASH_REMATCH[1]}, OPENSPEC_VERSION is $OPENSPEC_VERSION"
                fi
            fi
        done <"$file"
        [[ "$found" -eq 1 ]] || report "$file is missing a generatedBy stamp"
    done < <(find .agents/skills -type f -path '*/openspec-*/SKILL.md' | sort)
}

# join_continuations <file>: prints the file with every line that ends in a
# backslash joined to the next one, so "apt-get install -y \" followed by
# "shellcheck" is read as one command. A full-line comment is never joined,
# so a comment that ends in a backslash cannot swallow the line after it.
join_continuations() {
    awk '
        {
            if (buf == "" && $0 ~ /^[[:space:]]*#/) { print; next }
            if (sub(/[[:space:]]*\\[[:space:]]*$/, " ")) { buf = buf $0; next }
            print buf $0
            buf = ""
        }
        END { if (buf != "") print buf }
    ' "$1"
}

check_single_installs() {
    local setup="scripts/setup.sh" assets="scripts/lib/assets.sh" var file line action tool
    for var in ACTIONLINT_VERSION BATS_VERSION SHELLCHECK_VERSION SHFMT_VERSION TASK_VERSION; do
        if [[ ! -f "$setup" ]] || ! has_active "$setup" F "$var"; then
            report "$setup does not install from $var"
        fi
        if [[ ! -f "$assets" ]] || ! has_active "$assets" F "$var"; then
            report "$assets does not install from $var"
        fi
    done
    # Any install of these tools outside scripts/setup.sh is a second copy,
    # at any version: a package manager line naming the tool, or a download
    # of its installer or release.
    local tools='shellcheck|actionlint|shfmt|bats-core|bats|go-task|task'
    # Flags may sit between the manager and the verb (apt-get -y install,
    # apk --no-cache add).
    local pm_re="(apt-get|apt|apk|brew|dnf|yum|pip3?|pipx|npm|npx|go|cargo|snap|conda|mamba|gem|asdf|mise|choco|winget|scoop)[[:space:]]+(-[^[:space:]]+[[:space:]]+)*(install|add|i)[[:space:]]+(.*[[:space:]/@=])?($tools)([[:space:]@=:]|\$)"
    # A literal version assigned to any tool pin outside versions.sh.
    local literal_re='(^|[^A-Za-z0-9_])(ACTIONLINT|BATS|DIR_MCP|OPENSPEC|RENOVATE|SHELLCHECK|SHFMT|TASK|UV)_VERSION[[:space:]]*[:=][[:space:]]*["'\'']?v?[0-9]+\.[0-9]+'
    # A pre-commit repo that ships one of the tools brings its own copy.
    local hook_re='(^|[[:space:]-])repo:[[:space:]]*[^[:space:]]*(shellcheck|actionlint|shfmt|bats)'
    local download_re='taskfile\.dev/install\.sh|github\.com/(koalaman/shellcheck|rhysd/actionlint|mvdan/sh|bats-core/bats-core|go-task/task)/(releases|archive)'
    # A tool name directly followed by a version: joined by - _ @ : = / or
    # whitespace, with an optional -py suffix (shellcheck-py==0.10.0.1).
    # That covers release file names, image tags, tool@version, and
    # "shellcheck 0.10.0". A tool name and a semver that only share a line
    # (a step name that lists other versions, another tool's version) are
    # not a pin.
    local pinned_re='(shellcheck|actionlint|shfmt|bats-core|go-task/task)(-py)?[-_@:=/[:space:]]+[vV]?[0-9]+\.[0-9]+\.[0-9]+'
    local prev was_marker
    while IFS= read -r file; do
        [[ -n "$file" ]] || continue
        prev=""
        while IFS= read -r line || [[ -n "$line" ]]; do
            # The generated ARG default is a derived copy, not an install:
            # task versions:sync writes it under the marker line, and
            # check_synced verifies it. The same ARG without the marker
            # above it is still a literal.
            was_marker=0
            [[ "$prev" == "$ARG_MARKER" ]] && was_marker=1
            prev="$line"
            if [[ "$was_marker" -eq 1 && "$line" =~ ^ARG[[:space:]]+(NODE|UV|DIR_MCP)_VERSION=[0-9]+\.[0-9]+\.[0-9]+[[:space:]]*$ ]]; then
                continue
            fi
            # A comment that mentions an install is not an install.
            [[ "$line" =~ ^[[:space:]]*# ]] && continue
            # Nor is a trailing comment: "run: task lint # shellcheck 0.10.0"
            # and "uses: ./local-action # v1.2.3" are not installs either.
            line="${line%%[[:space:]]#*}"
            # An action for one of these tools brings its own copy, whatever
            # its tag or the case of its name. CI runs them through task
            # from scripts/setup.sh. A local ./ action is the repo's own.
            if [[ "$line" =~ (^|[[:space:]{,])uses:[[:space:]]*[\"\']?([^[:space:]\"\'@#,}]+) ]]; then
                action="$(printf '%s' "${BASH_REMATCH[2]}" | tr '[:upper:]' '[:lower:]')"
                if [[ "$action" != ./* && "$action" =~ (shellcheck|actionlint|shfmt|bats|go-task|setup-task) ]]; then
                    tool="${BASH_REMATCH[1]}"
                    [[ "$tool" == "setup-task" ]] && tool="task"
                    report "$file uses an action that installs ${tool}. Run it through task from scripts/setup.sh."
                    continue
                fi
            fi
            if [[ "$line" =~ $pm_re ]]; then
                report "$file installs ${BASH_REMATCH[5]} outside scripts/setup.sh. Run it through task from scripts/setup.sh."
                continue
            fi
            if [[ "$line" =~ $literal_re ]]; then
                report "$file assigns ${BASH_REMATCH[2]}_VERSION a literal. Read scripts/lib/versions.sh."
                continue
            fi
            if [[ "$line" =~ $hook_re ]]; then
                report "$file uses a pre-commit repo that installs ${BASH_REMATCH[2]}. Run it through task from scripts/setup.sh."
                continue
            fi
            if [[ "$line" =~ $download_re ]]; then
                report "$file downloads a toolchain tool outside scripts/setup.sh. Run it through task from scripts/setup.sh."
                continue
            fi
            if [[ "$line" =~ $pinned_re ]]; then
                report "$file installs a toolchain tool at a numeric version. Read scripts/lib/versions.sh."
            fi
        done < <(join_continuations "$file")
    done < <(find . \( -name .git -o -name node_modules -o -name .tools -o -name .venv \
        -o -path ./scripts/checks \) -prune -o -type f \
        \( -path './.github/workflows/*.yml' -o -path './.github/workflows/*.yaml' \
        -o -path './.github/actions/*.yml' -o -path './.github/actions/*.yaml' \
        -o -name 'Dockerfile' -o -name 'Dockerfile.*' -o -name '*.Dockerfile' \
        -o -name 'Taskfile*.yml' -o -name 'Taskfile*.yaml' \
        -o -name 'docker-compose*.yml' -o -name 'docker-compose*.yaml' \
        -o -name 'compose*.yml' -o -name 'compose*.yaml' \
        -o -name '.pre-commit-config.yaml' -o -name '.pre-commit-config.yml' \
        -o -path './scripts/*.sh' -o -path './scripts/*.bash' \) \
        -not -path ./scripts/setup.sh -not -path ./scripts/lib/assets.sh \
        -not -path ./scripts/lib/versions.sh -print 2>/dev/null | sort)
}

# scripts/lib/checksums.txt holds one SHA-256 per tool archive URL that
# scripts/lib/assets.sh builds from the pins. After a bump that skipped
# task tools:checksums, a full setup refuses the new archive and the old
# lines linger. The expected URLs come from assets.sh itself, so this
# check and the generator cannot disagree on the list.
check_checksums() {
    local assets="scripts/lib/assets.sh" sums="scripts/lib/checksums.txt"
    if [[ ! -f "$assets" ]]; then
        report "$assets is missing"
        return 0
    fi
    if [[ ! -f "$sums" ]]; then
        report "$sums is missing. Run task tools:checksums."
        return 0
    fi
    local expected recorded url
    # The subshell keeps assets.sh's names out of this script.
    expected="$(
        # shellcheck source=scripts/lib/assets.sh
        source "$assets"
        for tool in "${ASSET_TOOLS[@]}"; do
            for platform in "${SUPPORTED_PLATFORMS[@]}"; do
                asset_url "$tool" "${platform%-*}" "${platform#*-}"
            done
        done | LC_ALL=C sort -u
    )" || {
        report "$assets could not list the archive URLs for the pins"
        return 0
    }
    if [[ -z "$expected" ]]; then
        report "$assets lists no archive URLs"
        return 0
    fi
    # A line counts only with a 64-hex hash in front of the URL.
    recorded="$(awk '$1 ~ /^[0-9a-f]{64}$/ && NF == 2 { print $2 }' "$sums" | LC_ALL=C sort -u)"
    while IFS= read -r url; do
        [[ -n "$url" ]] || continue
        report "$sums has no checksum for $url. Run task tools:checksums."
    done < <(comm -23 <(printf '%s\n' "$expected") <(printf '%s\n' "$recorded"))
    while IFS= read -r url; do
        [[ -n "$url" ]] || continue
        report "$sums has a line for $url, which no pin in scripts/lib/versions.sh produces. Run task tools:checksums."
    done < <(comm -13 <(printf '%s\n' "$expected") <(printf '%s\n' "$recorded"))
}

check_node
check_uv
check_dir_mcp
check_setup_uv
check_build_args
check_synced
check_helm
check_npm_pins
check_openspec_stamps
check_single_installs
check_checksums

if [[ "$failed" -ne 0 ]]; then
    exit 1
fi
echo "All pinned tool versions match scripts/lib/versions.sh (node $NODE_VERSION, uv $UV_VERSION, dir-mcp $DIR_MCP_VERSION, dirctl $DIRCTL_VERSION, helm $HELM_VERSION)."
