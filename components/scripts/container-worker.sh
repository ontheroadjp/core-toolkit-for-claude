#!/usr/bin/env bash
# Run a delegated /task worker (Claude Code) in a container that sees only the current
# repository, the toolkit, the shared Git hooks and its own login (issue #601).
#
# Usage (from the target repository):
#   container-worker.sh build                              build the image
#   container-worker.sh login                              log in once (needs a terminal)
#   container-worker.sh start <prompt-file>                start a new worker conversation
#   container-worker.sh resume [--approved] <session-id> <prompt-file>
#                                                          continue the same conversation
#   container-worker.sh stop                               remove a leftover worker container
#
# The repository is read-only unless --approved is given. --approved is refused (exit 2) when this
# session has no verified approval for the current scope (issue #619).
#
# start / resume print a fixed header, a `---` line and the worker's answer (or the error):
#   worker_status: ok | failed | timeout | interrupted
#   session_id: <uuid>
#   container: removed | LEFT BEHIND (<name>) | UNKNOWN (<name>)   UNKNOWN: Docker did not answer
# Exit codes: 0 ok, 1 failed or timeout, 2 usage or environment error, 130 interrupted.
#
# Environment: CLAUDE_CODE_KIT_WORKER_TIMEOUT  limit for one run in seconds (default 7200)
set -euo pipefail

readonly CONFIG_VOLUME=claude-code-kit-worker-config
readonly CONTAINER_CONFIG_DIR=/opt/worker/.claude
readonly DEFAULT_TIMEOUT_SECONDS=7200
readonly TIMEOUT_EXIT_CODE=124
readonly KILLED_EXIT_CODE=137
readonly USAGE='usage: container-worker.sh build | login | start <prompt-file> | resume [--approved] <session-id> <prompt-file> | stop'

die() {
    printf 'container-worker.sh: %s\n' "$*" >&2
    exit 2
}

SCRIPT_PATH="$(readlink -f "${BASH_SOURCE[0]}")"
TOOLKIT_ROOT="$(cd "$(dirname "$SCRIPT_PATH")/../.." && pwd -P)"
CONTAINER_CONTEXT="$TOOLKIT_ROOT/components/container"
# shellcheck source=components/hooks/lib/session-id.sh
. "$TOOLKIT_ROOT/components/hooks/lib/session-id.sh"

# The tag follows the Dockerfile content, so an outdated image is never used silently.
image_name() {
    printf 'claude-code-kit-worker:%s' "$(session_id_hash_key "$(cat "$CONTAINER_CONTEXT/Dockerfile")")"
}

build_image() {
    local version
    version="$(claude --version 2>/dev/null | cut -d' ' -f1 || true)"
    docker build \
        --build-arg "CLAUDE_CODE_VERSION=${version:-latest}" \
        --build-arg "WORKER_UID=$(id -u)" \
        --build-arg "WORKER_GID=$(id -g)" \
        -t "$(image_name)" "$CONTAINER_CONTEXT"
}

require_image() {
    docker image inspect "$(image_name)" >/dev/null 2>&1 \
        || die 'worker image not found (or Docker is unavailable); run: container-worker.sh build'
}

login() {
    [ -t 0 ] || die 'login needs an interactive terminal'
    require_image
    docker run --rm -it --init \
        --mount "type=volume,src=$CONFIG_VOLUME,dst=$CONTAINER_CONFIG_DIR" \
        "$(image_name)" claude auth login
}

resolve_repository() {
    REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || die 'not inside a git repository'
    CONTAINER_NAME="claude-code-kit-worker-$(repo_key_resolve "$REPO_ROOT")"
}

# Prints absent, present or unknown. A failed query is not proof that the container is gone.
container_state() {
    local ids
    if ! ids="$(docker ps -aq --no-trunc --filter "$1" 2>/dev/null)"; then
        printf 'unknown'
    elif [ -n "$ids" ]; then
        printf 'present'
    else
        printf 'absent'
    fi
}

stop_worker() {
    resolve_repository
    case "$(container_state "name=^/${CONTAINER_NAME}\$")" in
        absent) printf 'no worker container for this repository\n'; return ;;
        unknown) die 'cannot query Docker; the worker container may still exist' ;;
    esac
    docker rm -f "$CONTAINER_NAME" >/dev/null
    printf 'removed %s\n' "$CONTAINER_NAME"
}

MOUNTS=()
bind_mount() {
    local path=$1 mode=${2:-}
    MOUNTS+=(--mount "type=bind,src=$path,dst=$path${mode:+,$mode}")
}

# True when mounting $1 would also expose the home directory or everything around a repository.
is_too_broad() {
    local base
    for base in "$(realpath -- "$HOME")" "$REPO_ROOT" "$TOOLKIT_ROOT"; do
        case "$base/" in
            "${1%/}"/*) return 0 ;;
        esac
    done
    return 1
}

# The caller's flag alone is not proof of an approval, so the record that
# verify-session-approved.sh left for this session and scope must exist too.
require_approval() {
    local verdict
    verdict="$(bash "$TOOLKIT_ROOT/components/scripts/check-delivery-snapshot.sh" --scope)" \
        || die "--approved refused, the approval state is unknown: ${verdict:-check failed}"
}

CREATED_DIRS=()
mount_writable_repository() {
    local path
    # An absent path cannot be mounted read-only, and the worker could create it. Empty
    # directories hold its place during the run; cleanup removes them again.
    for path in .git/hooks .codex; do
        [ ! -e "$REPO_ROOT/$path" ] || continue
        mkdir "$REPO_ROOT/$path" || die "cannot protect $path"
        CREATED_DIRS+=("$REPO_ROOT/$path")
    done
    bind_mount "$REPO_ROOT"
    # The host later runs Git and an agent in this tree; the worker must not change what they execute.
    for path in .git/config .git/hooks .claude .codex; do
        bind_mount "$REPO_ROOT/$path" readonly
    done
}

# Host paths are reused as is, because the installed toolkit links are absolute symlinks.
collect_mounts() {
    local access=$1 hooks_path hooks_root
    # Anything but an explicit approval gets the read-only mount. It covers the protected paths
    # as well, so no placeholder directories are needed.
    if [ "$access" = writable ]; then
        mount_writable_repository
    else
        bind_mount "$REPO_ROOT" readonly
    fi
    [ "$TOOLKIT_ROOT" = "$REPO_ROOT" ] || bind_mount "$TOOLKIT_ROOT" readonly

    hooks_path="$(git config --type=path core.hooksPath || true)"
    case "$hooks_path" in
        /*) ;;
        *) return 0 ;; # unset, or relative to the repository that is already mounted
    esac
    [ -d "$hooks_path" ] || return 0
    # Shared hooks call sibling scripts, so the repository that holds them is mounted.
    hooks_root="$(git -C "$hooks_path" rev-parse --show-toplevel 2>/dev/null || printf '%s' "$hooks_path")"
    case "$hooks_root" in
        "$REPO_ROOT"|"$TOOLKIT_ROOT") return 0 ;;
    esac
    # A home directory kept in Git would expose keys and logins. Then only the hooks are mounted:
    # a hook that needs a sibling script fails visibly instead of the isolation failing silently.
    if is_too_broad "$hooks_root"; then
        ! is_too_broad "$(realpath -- "$hooks_path")" \
            || die "core.hooksPath is too broad to mount: $hooks_path"
        hooks_root=$hooks_path
    fi
    bind_mount "$hooks_root" readonly
}

WORK_DIR=""
DOCKER_PID=""
INTERRUPTED=no

on_signal() {
    INTERRUPTED=yes
    [ -z "$DOCKER_PID" ] || kill -TERM "$DOCKER_PID" 2>/dev/null || true
}

cleanup() {
    local dir
    for dir in ${CREATED_DIRS[@]+"${CREATED_DIRS[@]}"}; do
        # rmdir keeps a directory that someone filled in the meantime.
        rmdir -- "$dir" 2>/dev/null || true
    done
    rm -rf "${WORK_DIR:?}"
}

# Prints what is known about the container this run created (cidfile). It never acts on another
# run's container with the same name.
remove_container() {
    local cid
    cid="$(cat "$WORK_DIR/cid" 2>/dev/null || true)"
    if [ -z "$cid" ]; then
        printf 'removed'
        return
    fi
    docker rm -f "$cid" >/dev/null 2>&1 || true
    case "$(container_state "id=$cid")" in
        absent) printf 'removed' ;;
        present) printf 'LEFT BEHIND (%s)' "$CONTAINER_NAME" ;;
        *) printf 'UNKNOWN (%s)' "$CONTAINER_NAME" ;;
    esac
}

run_worker() {
    local access=$1 prompt_file=$2 session_id=$3 exit_code=0 status removal started_at elapsed
    shift 3
    local timeout_seconds="${CLAUDE_CODE_KIT_WORKER_TIMEOUT:-$DEFAULT_TIMEOUT_SECONDS}"

    [ -f "$prompt_file" ] || die "prompt file not found: $prompt_file"
    [[ "$timeout_seconds" =~ ^[1-9][0-9]*$ ]] || die 'CLAUDE_CODE_KIT_WORKER_TIMEOUT must be a positive integer'
    resolve_repository
    [ -d "$REPO_ROOT/.git" ] || die 'linked worktrees and submodules are not supported; use a normal checkout'
    [ -e "$REPO_ROOT/.claude/commands/task.md" ] || die 'the toolkit is not installed in this repository; run install.sh'
    [ "$access" != writable ] || require_approval
    require_image
    case "$(container_state "name=^/${CONTAINER_NAME}\$")" in
        present) die "a worker container already exists for this repository ($CONTAINER_NAME); if it is a leftover, run: container-worker.sh stop" ;;
        unknown) die 'cannot query Docker' ;;
    esac

    WORK_DIR="$(mktemp -d)"
    trap cleanup EXIT
    trap on_signal INT TERM HUP
    collect_mounts "$access"

    # The identity goes to the container's global config: GIT_AUTHOR_* would also override the
    # identities that a repository's own tests set up.
    # shellcheck disable=SC2016 # expanded by the shell inside the container
    local entry='
        [ -z "$WORKER_GIT_NAME" ] || git config --global user.name "$WORKER_GIT_NAME"
        [ -z "$WORKER_GIT_EMAIL" ] || git config --global user.email "$WORKER_GIT_EMAIL"
        [ -z "$WORKER_GIT_HOOKS" ] || git config --global core.hooksPath "$WORKER_GIT_HOOKS"
        unset WORKER_GIT_NAME WORKER_GIT_EMAIL WORKER_GIT_HOOKS
        limit=$1; shift
        exec timeout --kill-after=30 "$limit" claude "$@"'

    started_at=$SECONDS
    # Run in the background: bash handles a trap during `wait`, but not during a foreground command.
    docker run --rm -i --init --cidfile "$WORK_DIR/cid" --name "$CONTAINER_NAME" \
        --cap-drop ALL --security-opt no-new-privileges \
        --mount "type=volume,src=$CONFIG_VOLUME,dst=$CONTAINER_CONFIG_DIR" \
        "${MOUNTS[@]}" --workdir "$REPO_ROOT" \
        --env "WORKER_GIT_NAME=$(git config user.name || true)" \
        --env "WORKER_GIT_EMAIL=$(git config user.email || true)" \
        --env "WORKER_GIT_HOOKS=$(git config --global --type=path core.hooksPath || true)" \
        "$(image_name)" bash -c "$entry" worker "$timeout_seconds" \
        -p --output-format json --dangerously-skip-permissions "$@" \
        <"$prompt_file" >"$WORK_DIR/out" 2>"$WORK_DIR/err" &
    DOCKER_PID=$!
    [ "$INTERRUPTED" = no ] || on_signal # a signal that arrived before the PID was known
    while :; do
        exit_code=0
        wait "$DOCKER_PID" || exit_code=$?
        # A trapped signal ends `wait` early; keep waiting until the client has really exited.
        kill -0 "$DOCKER_PID" 2>/dev/null || break
    done
    elapsed=$((SECONDS - started_at))
    removal="$(remove_container)"

    # Claude Code can report a failure (login, rate limit) with is_error and subtype "success".
    if [ "$INTERRUPTED" = yes ]; then
        status=interrupted
    elif [ "$exit_code" -eq "$TIMEOUT_EXIT_CODE" ]; then
        status=timeout
    elif [ "$exit_code" -eq "$KILLED_EXIT_CODE" ] && [ "$elapsed" -ge "$timeout_seconds" ]; then
        # `timeout --kill-after` ends this way; before the limit it is another kill, such as OOM.
        status=timeout
    elif [ "$exit_code" -eq 0 ] && jq -e '.is_error == false' "$WORK_DIR/out" >/dev/null 2>&1; then
        status=ok
    else
        status=failed
    fi

    printf 'worker_status: %s\nsession_id: %s\ncontainer: %s\n---\n' "$status" "$session_id" "$removal"
    if ! jq -er '.result // empty' "$WORK_DIR/out" 2>/dev/null; then
        printf 'no worker result (exit code %s)\n' "$exit_code"
        tail -n 20 "$WORK_DIR/out" "$WORK_DIR/err"
    fi
    case "$status" in
        ok) return 0 ;;
        interrupted) exit 130 ;;
        *) exit 1 ;;
    esac
}

command -v docker >/dev/null 2>&1 || die 'docker not found'
command -v jq >/dev/null 2>&1 || die 'jq not found'

case "${1:-}:$#" in
    build:1) build_image ;;
    login:1) login ;;
    stop:1) stop_worker ;;
    start:2)
        # Chosen here, not by Claude Code, so that an interrupted first run can still be resumed.
        session_id="$(cat /proc/sys/kernel/random/uuid)"
        run_worker readonly "$2" "$session_id" --session-id "$session_id"
        ;;
    resume:3|resume:4)
        access='readonly'
        if [ $# -eq 4 ]; then
            [ "$2" = --approved ] || die "$USAGE"
            access=writable
            shift
        fi
        [[ "$2" =~ ^[0-9a-f-]{36}$ ]] || die 'resume needs the session_id printed by start'
        run_worker "$access" "$3" "$2" --resume "$2"
        ;;
    *) die "$USAGE" ;;
esac
