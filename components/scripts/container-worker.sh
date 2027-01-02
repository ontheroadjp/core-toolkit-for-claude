#!/usr/bin/env bash
# Run a delegated /task worker (Claude Code, Codex CLI or Antigravity CLI) in a container that sees
# only the current repository, the toolkit, the shared Git hooks and its own login (issues #601,
# #657, #659). The reviewer of /review-merge runs the same way, always read-only (issues #664, #712).
#
# Usage (from the target repository):
#   container-worker.sh build [--agent <agent>]            build the agent's image
#   container-worker.sh login [--agent <agent>]            log in once (needs a terminal)
#   container-worker.sh start [--agent <agent>] [--approved] <prompt-file>
#                                                          start a new worker conversation
#   container-worker.sh resume [--agent <agent>] [--approved] <session-id> <prompt-file>
#   container-worker.sh resume-approved --agent <agent> <session-id> <prompt-file>
#       (parent | reapproved | work[-multi] <issue> <base> [--changed] [--save-input])
#                                                          continue the same conversation
#   container-worker.sh review [--agent <agent>] <review-dir> <prompt-file>
#                                                          run one read-only review in a new conversation
#   container-worker.sh stop                               remove all worker containers of the repository
#
# login, start, resume and review build the agent's image first if it is missing, for example after a
# toolkit update changed the Dockerfile (issue #676).
#
# <agent> is claude, codex or agy. The default is agy for review and claude for everything else. A
# conversation can only be resumed with its own agent.
# Logins use a subscription; API keys from the host environment are never passed on.
#
# start and resume pass one GitHub token to the container as GH_TOKEN, for read-only investigation with
# gh: the read-only token saved by gh-readonly-token.sh, else CLAUDE_CODE_KIT_GH_READONLY_TOKEN. If
# there is none, or it cannot read the target repository (with a warning on stderr), the token of the
# host's gh login is used. Without any the worker runs without GitHub access. A review never gets a
# token (issues #748, #751).
#
# The repository is read-only unless --approved is given. --approved is refused (exit 2) when this
# session has no verified approval for the current scope (issue #619).
#
# review mounts <review-dir> (the PR data) read-only at the same path, leaves out the shared Git
# hooks, and never makes anything writable but the login volume.
#
# One repository has either one writable run or read-only runs of different agents, never both, so
# that plans can be made in parallel while nothing changes the tree (issue #684).
#
# start / resume / review print a fixed header, a `---` line and the worker's answer (or the error):
#   worker_status: ok | failed | timeout | interrupted
#   worker_agent: claude | codex | agy
#   session_id: <uuid> | unknown                           unknown: Codex or agy ended before reporting it
#   container: removed | LEFT BEHIND (<name>) | UNKNOWN (<name>)   UNKNOWN: Docker did not answer
# Exit codes: 0 ok, 1 failed or timeout, 2 usage or environment error, 130 interrupted.
#
# Every start / resume / review also appends one JSON line with its outcome to a host-local log, which
# scripts/analyze_worker_friction.py reads (issue #709). It holds names, codes and times only, never
# prompts, answers, error texts or command output. SIGKILL and a missing jq leave no line.
#
# Environment: CLAUDE_CODE_KIT_WORKER_TIMEOUT  limit for one run in seconds (default 7200, review 1800)
#              CLAUDE_CODE_KIT_WORKER_LOG      run log (default <state home>/container-worker/runs.jsonl)
#              CLAUDE_CODE_KIT_GH_READONLY_TOKEN  read-only GitHub token for workers (see above)
set -euo pipefail

readonly CONFIG_VOLUME=claude-code-kit-worker-config
readonly UUID_PATTERN='^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
readonly DEFAULT_TIMEOUT_SECONDS=7200
readonly DEFAULT_REVIEW_TIMEOUT_SECONDS=1800
readonly TOKEN_CHECK_TIMEOUT_SECONDS=10
readonly TIMEOUT_EXIT_CODE=124
readonly KILLED_EXIT_CODE=137
readonly DOCKER_ERROR_EXIT_CODE=125 # `docker run` could not start the container
readonly RUN_LOG_SCHEMA=1
# The container has its own /tmp, so one fixed session ID is enough. It stays the same for every agent
# and across resumes, and session-paths.sh in the container resolves to the same directory (issue #675).
readonly WORKER_KIT_SESSION_ID=container-worker
readonly WORKER_TMP_ROOT=/tmp/claude-code-kit
readonly USAGE='usage: container-worker.sh build [--agent claude|codex|agy] | login [--agent claude|codex|agy] | start [--agent claude|codex|agy] [--approved] <prompt-file> | resume [--agent claude|codex|agy] [--approved] <session-id> <prompt-file> | review [--agent claude|codex|agy] <review-dir> <prompt-file> | stop'

# Why the run did not succeed, as a fixed name for the run log.
ERROR_REASON=other
die() {
    printf 'container-worker.sh: %s\n' "$*" >&2
    exit 2
}
# die_because image|docker_unavailable|approval|conflict <message>
die_because() {
    ERROR_REASON=$1
    shift
    die "$@"
}

SCRIPT_PATH="$(readlink -f "${BASH_SOURCE[0]}")"
TOOLKIT_ROOT="$(cd "$(dirname "$SCRIPT_PATH")/../.." && pwd -P)"
CONTAINER_CONTEXT="$TOOLKIT_ROOT/components/container"
# shellcheck source=components/hooks/lib/session-id.sh
. "$TOOLKIT_ROOT/components/hooks/lib/session-id.sh"

# --- Agent adapters: everything that differs between the CLIs is in this section. ---
#
# select_agent sets the constants of one agent:
#   AGENT_VOLUME, AGENT_CONFIG_DIR   the login volume and where it is mounted below /opt/worker
#   AGENT_LOGIN                      the login command
#   AGENT_INPUT                      turns the prompt file (stdin) into what the CLI reads
# Each agent <a> also provides:
#   <a>_start, <a>_resume <session-id>   set AGENT_COMMAND; the prompt arrives on stdin
#   <a>_review <review-dir>              the same for one review, which always is a new conversation
#   <a>_answer <output> <session-id>     print the answer or the reported error; succeed only when
#                                        the output proves that the run completed
#   <a>_session_id <output>              only if <a>_start cannot choose SESSION_ID in advance
AGENT=""
AGENT_COMMAND=()
SESSION_ID=""

select_agent() {
    AGENT=$1
    case "$AGENT" in
        claude)
            AGENT_VOLUME=$CONFIG_VOLUME
            AGENT_CONFIG_DIR=.claude
            AGENT_LOGIN=(claude auth login)
            AGENT_INPUT=(cat)
            ;;
        codex)
            AGENT_VOLUME="$CONFIG_VOLUME-codex"
            AGENT_CONFIG_DIR=.codex
            AGENT_LOGIN=(codex login --device-auth)
            AGENT_INPUT=(cat)
            ;;
        agy)
            AGENT_VOLUME="$CONFIG_VOLUME-agy"
            AGENT_CONFIG_DIR=.gemini/antigravity-cli
            AGENT_LOGIN=(agy login --no-browser)
            # agy reads a prompt from stdin only as a stream-json event; `-p` needs it as an argument.
            AGENT_INPUT=(jq -Rsc '{event: "user", message: {content: .}}')
            ;;
        *) die "unknown agent: $AGENT (use claude, codex or agy)" ;;
    esac
}

# A review reads untrusted PR data. The mounts protect the repository and the host, but the login
# volume stays writable and readable. The reviewers therefore get as few tools as their CLI allows, to
# keep it out of reach of injected instructions; codex_review names the exception (issues #664, #712).

CLAUDE_BASE=(claude -p --output-format json)
# By default Claude Code ends commit messages with a Co-Authored-By line. Its email address is a blocking
# review finding that can only be fixed by rewriting pushed history (issue #729).
CLAUDE_RUN=("${CLAUDE_BASE[@]}" --dangerously-skip-permissions --settings '{"attribution":{"commit":""}}')

# The ID is chosen here, not by Claude Code, so that an interrupted first run can still be resumed.
claude_start() {
    SESSION_ID="$(cat /proc/sys/kernel/random/uuid)"
    AGENT_COMMAND=("${CLAUDE_RUN[@]}" --session-id "$SESSION_ID")
}

claude_resume() {
    AGENT_COMMAND=("${CLAUDE_RUN[@]}" --resume "$1")
}

# --restricted also ignores the settings files and confines the file tools to the repository and $1.
claude_review() {
    SESSION_ID="$(cat /proc/sys/kernel/random/uuid)"
    AGENT_COMMAND=("${CLAUDE_BASE[@]}" --restricted --tools 'Read,Grep,Glob' --strict-mcp-config
        --disable-slash-commands --permission-mode dontAsk --session-id "$SESSION_ID" --add-dir "$1")
}

# Claude Code can report a failure (login, rate limit) with is_error and subtype "success".
claude_answer() {
    jq -r '.result // empty' "$1" 2>/dev/null || true
    jq -e '.is_error == false' "$1" >/dev/null 2>&1
}

CODEX_RUN_OPTIONS=(--json --dangerously-bypass-approvals-and-sandbox)
# With this setting off, Codex hides variables named *TOKEN* from its commands, so gh would not see
# GH_TOKEN. The default has differed between versions (issue #748).
CODEX_KEEP_TOKEN=(-c shell_environment_policy.ignore_default_excludes=true)

codex_start() {
    AGENT_COMMAND=(codex exec "${CODEX_RUN_OPTIONS[@]}" "${CODEX_KEEP_TOKEN[@]}" -)
}

codex_resume() {
    AGENT_COMMAND=(codex exec resume "${CODEX_RUN_OPTIONS[@]}" "${CODEX_KEEP_TOKEN[@]}" "$1" -)
}

# Codex reads files only through shell commands, and its own read-only sandbox needs user namespaces,
# which this container does not allow. Its commands are therefore limited by the mounts alone: injected
# instructions could still read or change the Codex login volume, as in a planning run. The user
# accepted this risk (issue #712). The other options keep configuration, rules, hooks and extensions
# from the volume or the repository out of the review.
codex_review() {
    AGENT_COMMAND=(codex exec "${CODEX_RUN_OPTIONS[@]}" --ephemeral --ignore-user-config --ignore-rules
        --web-search disabled --disable apps --disable plugins --disable hooks --no-read-memories -)
}

# Codex chooses the ID and reports it first. The output of an interrupted run can end in the middle
# of a line, so unreadable lines are skipped here; codex_answer rejects them.
codex_session_id() {
    jq -Rnr --arg uuid "$UUID_PATTERN" 'first(
        inputs | fromjson? | objects | select(.type == "thread.started")
        | .thread_id | strings | select(test($uuid)))' "$1" 2>/dev/null || true
}

# The JSONL is accepted only if every line is an event, it belongs to this one conversation, and its
# last turn completed with a message. An `error` before that completion was a retry that recovered:
# the JSONL does not mark it as such, but after a fatal one Codex also exits with 1.
# <session-id> is empty if no valid ID was found; it must not match an event with an empty ID.
codex_answer() {
    local verdict
    verdict="$(jq -Rn --arg id "$2" '
        [inputs | (fromjson? // null) | if type == "object" then . else {type: "invalid"} end] as $events
        | [$events[] | select(.type | IN("turn.started", "turn.completed", "turn.failed", "error"))] as $states
        | (reduce $events[] as $event (null;
            if $event.type == "turn.started" then null
            elif $event.type == "item.completed" and $event.item.type? == "agent_message"
            then $event.item.text
            else . end)) as $message
        | ([$events[] | select(.type == "turn.failed")] | last) as $failure
        | if $failure then {ok: false, text: $failure.error.message?}
          elif $states[-1].type == "error" then {ok: false, text: $states[-1].message}
          elif $id != "" and all($events[]; .type != "invalid")
            and [$events[] | select(.type == "thread.started") | .thread_id] == [$id]
            and $states[-1].type == "turn.completed"
            and ($message | type == "string" and test("\\S"))
          then {ok: true, text: $message}
          else {ok: false, text: null} end' "$1" 2>/dev/null)" || return 1
    jq -r '.text // empty' <<<"$verdict"
    [ "$(jq .ok <<<"$verdict")" = true ]
}

# Without --no-server a run could attach to a shared server that outlives it.
AGY_BASE=(agy --no-server --input-format stream-json --output-format stream-json)
AGY_RUN=("${AGY_BASE[@]}" --dangerously-skip-permissions)
# The model and the deny rules are the same as in the host command of review-merge.md.
readonly REVIEW_MODEL=gemini-4-neon-medium
readonly REVIEW_SETTINGS='{"agentMode":"","permissions":{"deny":["write_file(*)","command(*)","mcp(*)","execute_url(*)"]}}'

agy_start() {
    AGENT_COMMAND=("${AGY_RUN[@]}")
}

agy_resume() {
    AGENT_COMMAND=("${AGY_RUN[@]}" --resume "$1")
}

# The deny rules only work while permission checks are not skipped (issue #664).
agy_review() {
    AGENT_COMMAND=("${AGY_BASE[@]}" --model "$REVIEW_MODEL" --disable-slash-commands
        --settings "$REVIEW_SETTINGS" --add-dir "$1")
}

# As with Codex, the ID is reported first and an interrupted output can end in the middle of a line.
agy_session_id() {
    jq -Rnr --arg uuid "$UUID_PATTERN" 'first(
        inputs | fromjson? | objects | select(.event == "init")
        | .conversation_id | strings | select(test($uuid)))' "$1" 2>/dev/null || true
}

# The stream is accepted only if every line is an event, it belongs to this one conversation, and it
# ends with its only result, which is a success with a message.
agy_answer() {
    local verdict
    verdict="$(jq -Rn --arg id "$2" '
        [inputs | (fromjson? // null) | if type == "object" then . else {event: "invalid"} end] as $events
        | [$events[] | select(.event == "result") | .result | objects] as $results
        | $results[-1] as $result
        | if $result and $result.status != "SUCCESS"
          then {ok: false, text: ([$result.error, "agy ended with status \($result.status)"]
            | map(strings | select(test("\\S"))) | first)}
          elif $id != "" and all($events[]; .event != "invalid")
            and [$events[] | select(.event == "init") | .conversation_id] == [$id]
            and ($results | length) == 1 and $events[-1].event == "result"
            and $result.conversation_id == $id
            and ($result.response | type == "string" and test("\\S"))
          then {ok: true, text: $result.response}
          else {ok: false, text: null} end' "$1" 2>/dev/null)" || return 1
    jq -r '.text // empty' <<<"$verdict"
    [ "$(jq .ok <<<"$verdict")" = true ]
}

# --- End of the agent adapters. ---

# The tag follows the Dockerfile content, so an outdated image is never used silently.
image_name() {
    printf 'claude-code-kit-worker-%s:%s' "$AGENT" "$(session_id_hash_key "$(cat "$CONTAINER_CONTEXT/Dockerfile")")"
}

build_image() {
    local version
    # Some CLIs print more than the version: "2.1.0 (Claude Code)", "codex-cli 0.180.0".
    version="$("$AGENT" --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+[^ ]*' | head -n 1 || true)"
    docker build --target "$AGENT" \
        --build-arg "AGENT_VERSION=${version:-latest}" \
        --build-arg "WORKER_UID=$(id -u)" \
        --build-arg "WORKER_GID=$(id -g)" \
        -t "$(image_name)" "$CONTAINER_CONTEXT"
}

# `docker image inspect` fails in the same way for a missing image and an unreachable Docker, so the
# daemon is asked separately: a build only helps in the first case (issue #676).
IMAGE_BUILT=false
ensure_image() {
    local image output
    image="$(image_name)"
    ! docker image inspect "$image" >/dev/null 2>&1 || return 0
    output="$(docker version --format '{{.Server.Version}}' 2>&1)" || die_because docker_unavailable "Docker is unavailable: $output"
    printf 'container-worker.sh: worker image %s not found; building it\n' "$image" >&2
    # The caller reads the header from stdout, and a complete build log would flood its context.
    output="$(build_image 2>&1)" \
        || die_because image "cannot build the worker image; to retry, run: container-worker.sh build --agent $AGENT
$(tail -n 20 <<<"$output" | cut -c1-500)"
    IMAGE_BUILT=true
}

login() {
    [ -t 0 ] || die 'login needs an interactive terminal'
    ensure_image
    docker run --rm -it --init \
        --mount "type=volume,src=$AGENT_VOLUME,dst=/opt/worker/$AGENT_CONFIG_DIR" \
        "$(image_name)" "${AGENT_LOGIN[@]}"
}

# Resolve the target directory from ${SESSION_TMP_DIR}/work-dir.txt when present, falling back to
# the current directory when absent (issue #667).
TARGET_DIR=""
PARENT_MANIFEST=""
resolve_target_dir() {
    local session_tmp work_dir_file work_dir
    if session_tmp="$(bash "$TOOLKIT_ROOT/components/hooks/lib/session-paths.sh" session-tmp-dir 2>/dev/null)" \
        && [ -n "$session_tmp" ]; then
        work_dir_file="$session_tmp/work-dir.txt"
        if [ -e "$work_dir_file" ] || [ -L "$work_dir_file" ]; then
            if [ -L "$work_dir_file" ] || [ ! -f "$work_dir_file" ]; then
                die "work-dir.txt must be a regular file: $work_dir_file"
            fi
            work_dir="$(cat "$work_dir_file")"
            case "$work_dir" in
                ''|*$'\n'*) die "work-dir.txt must contain a single directory path: $work_dir_file" ;;
            esac
            [ -d "$work_dir" ] || die "target directory in work-dir.txt not found: $work_dir"
            TARGET_DIR="$(cd "$work_dir" && pwd -P)"
            PARENT_MANIFEST="$session_tmp/worktree-untracked-symlinks.txt"
            return 0
        fi
    fi
    TARGET_DIR="$(pwd -P)"
}

REPO_ROOT=""
REPO_KEY=""
WRITER_NAME=""
CONTAINER_NAME=""
GIT_DIR=""
COMMON_GIT_DIR=""
IS_LINKED_WORKTREE=no
MAIN_REPO_ROOT=""
resolve_repository() {
    local git_dir common_git_dir is_bare
    resolve_target_dir
    REPO_ROOT="$(git -C "$TARGET_DIR" rev-parse --show-toplevel 2>/dev/null)" || die 'not inside a git repository'
    REPO_ROOT="$(cd "$REPO_ROOT" && pwd -P)"
    git_dir="$(git -C "$REPO_ROOT" rev-parse --git-dir 2>/dev/null)" || die 'cannot resolve git directory'
    common_git_dir="$(git -C "$REPO_ROOT" rev-parse --git-common-dir 2>/dev/null)" || die 'cannot resolve common git directory'
    GIT_DIR="$(cd "$REPO_ROOT" && cd "$git_dir" && pwd -P)"
    COMMON_GIT_DIR="$(cd "$REPO_ROOT" && cd "$common_git_dir" && pwd -P)"
    IS_LINKED_WORKTREE=no
    MAIN_REPO_ROOT=""
    if [ "$GIT_DIR" != "$COMMON_GIT_DIR" ]; then
        IS_LINKED_WORKTREE=yes
        # A non-bare main repository sits directly above its .git directory.
        is_bare="$(git -C "$COMMON_GIT_DIR" rev-parse --is-bare-repository 2>/dev/null || printf 'true')"
        if [ "$is_bare" = false ] && [ "$(basename "$COMMON_GIT_DIR")" = .git ]; then
            MAIN_REPO_ROOT="$(cd "$COMMON_GIT_DIR/.." && pwd -P)"
        fi
    fi
    REPO_KEY="$(repo_key_resolve "$REPO_ROOT")"
    WRITER_NAME="claude-code-kit-worker-$REPO_KEY"
}

# The names carry the rule "one writer or several readers": Docker itself refuses a second writer and
# a second reader of the same agent, whose runs would share one login volume.
readonly READER_SUFFIX_PATTERN='-(claude|codex|agy)'
all_workers_filter() { printf 'name=^/%s(%s)?$' "$WRITER_NAME" "$READER_SUFFIX_PATTERN"; }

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

stop_workers() {
    local names name
    resolve_repository
    names="$(docker ps -a --filter "$(all_workers_filter)" --format '{{.Names}}' 2>/dev/null)" \
        || die 'cannot query Docker; a worker container may still exist'
    if [ -z "$names" ]; then
        printf 'no worker container for this repository\n'
        return
    fi
    while IFS= read -r name; do
        docker rm -f "$name" >/dev/null
        printf 'removed %s\n' "$name"
    done <<<"$names"
}

# Refuses a run that would break the rule above. A reader and a writer that start at the same moment
# can both pass; the reader then sees a tree in progress, but the tree itself has one writer.
require_free_slot() {
    local access=$1 filter
    if [ "$access" = writable ]; then
        CONTAINER_NAME=$WRITER_NAME
        filter="$(all_workers_filter)"
    else
        CONTAINER_NAME="$WRITER_NAME-$AGENT"
        filter="name=^/$WRITER_NAME(-$AGENT)?\$"
    fi
    case "$(container_state "$filter")" in
        present) die_because conflict "a conflicting worker container already exists for this repository ($WRITER_NAME or $WRITER_NAME-<agent>); if it is a leftover, run: container-worker.sh stop" ;;
        unknown) die_because docker_unavailable 'cannot query Docker' ;;
    esac
}

MOUNTS=()
MOUNTED_PATHS=()
bind_mount() {
    local path=$1 mode=${2:-} existing
    for existing in ${MOUNTED_PATHS[@]+"${MOUNTED_PATHS[@]}"}; do
        [ "$existing" != "$path" ] || return 0
    done
    MOUNTED_PATHS+=("$path")
    MOUNTS+=(--mount "type=bind,src=$path,dst=$path${mode:+,$mode}")
}

# True when mounting $1 would also expose the home directory or everything around a repository.
is_too_broad() {
    local base prefix=${1%/} # empty for /, which contains everything
    for base in "$(realpath -- "$HOME")" "$REPO_ROOT" "$TOOLKIT_ROOT" ${MAIN_REPO_ROOT:+"$MAIN_REPO_ROOT"}; do
        case "$base/" in
            "$prefix"/*) return 0 ;;
        esac
    done
    return 1
}

# The caller's flag alone is not proof of an approval, so the record that
# verify-session-approved.sh left for this session and scope must exist too.
require_approval() {
    local verdict
    verdict="$(bash "$TOOLKIT_ROOT/components/scripts/check-delivery-snapshot.sh" --scope)" \
        || die_because approval "--approved refused, the approval state is unknown: ${verdict:-check failed}"
}

# Directories from which an agent on the host takes what it executes: MCP servers, skills and rules.
# agy reads all four .agents spellings, and .gemini/config.json can point it to yet another directory
# (issue #659). Git hooks are protected separately under $COMMON_GIT_DIR/hooks so linked worktrees
# protect the shared hooks directory rather than a non-existent worktree .git/hooks (issue #667).
readonly PROTECTED_DIRS=(.claude .codex .toolkit .agents .agent _agents _agent .gemini)

CREATED_DIRS=()
protect_dir() {
    local dir=$1
    # An absent path cannot be mounted read-only, and the worker could create it. Empty
    # directories hold its place during the run; cleanup removes them again.
    if [ ! -e "$dir" ] && [ ! -L "$dir" ]; then
        mkdir "$dir" || die "cannot protect $dir"
        CREATED_DIRS+=("$dir")
    fi
    bind_mount "$dir" readonly
}

mount_writable_repository() {
    local path
    if [ "$IS_LINKED_WORKTREE" = yes ]; then
        # Main repository is read-only so symlinks from the worktree to untracked paths
        # (e.g., .claude/, .codex/, node_modules) resolve without allowing writes there.
        [ -z "$MAIN_REPO_ROOT" ] || bind_mount "$MAIN_REPO_ROOT" readonly
        bind_mount "$COMMON_GIT_DIR"
    fi
    bind_mount "$REPO_ROOT"
    # Docker follows bind destination symlinks. Never redirect L0 protection elsewhere.
    local l0="$REPO_ROOT/docs/L0_concept"
    if [[ -L "$REPO_ROOT/docs" || -L "$l0" ]]; then
        die "cannot protect L0 through a symbolic link: $l0"
    elif [[ -e "$l0" ]]; then
        [[ -d "$l0" ]] || die "expected an L0 directory: $l0"
        bind_mount "$l0" readonly
    fi
    # The host later runs Git and an agent in this tree; the worker must not change what they execute.
    bind_mount "$COMMON_GIT_DIR/config" readonly
    protect_dir "$COMMON_GIT_DIR/hooks"
    # In a linked worktree, .git is a pointer file; keep it read-only so the worker cannot redirect gitdir.
    [ "$IS_LINKED_WORKTREE" != yes ] || bind_mount "$REPO_ROOT/.git" readonly
    for path in "${PROTECTED_DIRS[@]}"; do
        protect_dir "$REPO_ROOT/$path"
    done
}

# Set only for a review: the directory with the PR data.
REVIEW_DIR=""

# Host paths are reused as is, because the installed toolkit links are absolute symlinks.
collect_mounts() {
    local access=$1 hooks_path hooks_root
    # Anything but an explicit approval gets the read-only mount. It covers the protected paths
    # as well, so no placeholder directories are needed.
    if [ "$access" = writable ]; then
        mount_writable_repository
    else
        if [ "$IS_LINKED_WORKTREE" = yes ]; then
            [ -z "$MAIN_REPO_ROOT" ] || bind_mount "$MAIN_REPO_ROOT" readonly
            bind_mount "$COMMON_GIT_DIR" readonly
        fi
        bind_mount "$REPO_ROOT" readonly
    fi
    bind_mount "$TOOLKIT_ROOT" readonly
    if [ -n "$REVIEW_DIR" ]; then
        bind_mount "$REVIEW_DIR" readonly
        return 0 # a review never commits, so it gets no shared hooks
    fi

    hooks_path="$(git -C "$REPO_ROOT" config --type=path core.hooksPath || true)"
    case "$hooks_path" in
        /*) ;;
        *) return 0 ;; # unset, or relative to the repository that is already mounted
    esac
    [ -d "$hooks_path" ] || return 0
    # Shared hooks call sibling scripts, so the repository that holds them is mounted.
    hooks_root="$(git -C "$hooks_path" rev-parse --show-toplevel 2>/dev/null || printf '%s' "$hooks_path")"
    case "$hooks_root" in
        "$REPO_ROOT"|"$TOOLKIT_ROOT"|"$MAIN_REPO_ROOT") return 0 ;;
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

# The GitHub token of this run; empty means that the worker gets none.
WORKER_GH_TOKEN=""
resolve_gh_token() {
    local readonly_token error=""
    readonly_token="$(bash "$TOOLKIT_ROOT/components/scripts/gh-readonly-token.sh" print 2>/dev/null)" || readonly_token=""
    # One request for the target repository finds an expired token as well as one that does not cover it.
    if [ -n "$readonly_token" ] && error="$(cd "$REPO_ROOT" && GH_TOKEN="$readonly_token" \
        timeout "$TOKEN_CHECK_TIMEOUT_SECONDS" gh api --method GET 'repos/{owner}/{repo}/issues?per_page=1' --silent 2>&1 </dev/null)"; then
        WORKER_GH_TOKEN=$readonly_token
        return 0
    fi
    # GitHub access is optional: without gh or a login the worker reports the records as unchecked.
    WORKER_GH_TOKEN="$(gh auth token --hostname github.com 2>/dev/null </dev/null)" || WORKER_GH_TOKEN=""
    [ -n "$readonly_token" ] || return 0
    # The user prefers a worker with write permission to one that cannot read GitHub (issue #751).
    printf 'container-worker.sh: warning: the read-only GitHub token cannot read this repository (%s); ' \
        "$(head -n 1 <<<"${error:-no answer from GitHub}")" >&2
    if [ -n "$WORKER_GH_TOKEN" ]; then
        printf "the worker uses the host's gh login with all of its permissions. " >&2
    else
        # The check may have failed only on the host, so the token is still worth a try.
        WORKER_GH_TOKEN=$readonly_token
        printf 'the host has no gh login either, so the worker may be unable to read GitHub. ' >&2
    fi
    printf 'To replace the token, run in a terminal: .toolkit/scripts/gh-readonly-token.sh set\n' >&2
}

# A worker can print its own environment, and the caller keeps what this script prints.
redact_gh_token() {
    local text
    text="$(cat)"
    printf '%s\n' "${text//"$WORKER_GH_TOKEN"/[redacted]}"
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

# --- Run log (issue #709). ---
# It is kept outside sessions/, which the Stop hook deletes, because the analysis spans sessions.
RUN_STATUS="" # empty until the worker has ended
RUN_STARTED_AT=""
metric_start=""
metric_end=""

worker_metrics() {
    local reader="$TOOLKIT_ROOT/components/scripts/worker-metrics.py"
    [[ -n "$metric_start" && -n "$metric_end" && "$SESSION_ID" =~ $UUID_PATTERN ]] || return 1
    if [[ "$AGENT" == codex && "$subcommand" == review ]]; then
        timeout -k 1 5 python3 -IB "$reader" review "$WORK_DIR/out" "$metric_start" "$metric_end"
    else
        # Only numeric results leave the volume. Never export the transcript (#767).
        timeout -k 1 5 docker run --rm -i --network none --read-only --cap-drop ALL \
            --mount "type=volume,src=$AGENT_VOLUME,dst=/logs,readonly" \
            "$(image_name)" python3 -IB - "$AGENT" /logs "$metric_start" "$metric_end" "$SESSION_ID" <"$reader"
    fi
}
WORKER_EXIT_CODE=""
CONTAINER_STATE=""

# Prints the repository name and the branch, one per line. A linked worktree counts as its main
# repository. Runs in a subshell, because a run can end before or while the repository is resolved.
run_location() {
    [ -n "$REPO_ROOT" ] || resolve_repository
    if [ -n "$MAIN_REPO_ROOT" ]; then
        basename "$MAIN_REPO_ROOT"
    elif [ "$IS_LINKED_WORKTREE" = yes ]; then
        basename "$COMMON_GIT_DIR" .git
    else
        basename "$REPO_ROOT"
    fi
    git -C "$REPO_ROOT" branch --show-current
}

# record_run <exit code of this script>
record_run() {
    local exit_code=$1 status=$RUN_STATUS reason=$ERROR_REASON repo="" branch="" session line log
    if [ -z "$status" ] && [ "$exit_code" -eq 0 ]; then
        # Success always sets a status. Bash reports 0 here when a signal ended the script before
        # on_signal was installed, for example during an image build.
        status=interrupted reason="" exit_code=""
    fi
    { IFS= read -r repo; IFS= read -r branch; } <<<"$(run_location 2>/dev/null)"
    session="$(session_id_resolve "")"
    case "$session" in process-*) session="" ;; esac # changes with every call
    local duration=$SECONDS metrics
    metrics="$(worker_metrics)" || metrics=""
    line="$(jq -cn --argjson schema "$RUN_LOG_SCHEMA" --arg ts "$RUN_STARTED_AT" --argjson duration "$duration" \
        --arg id "$SESSION_ID" --arg uuid "$UUID_PATTERN" --arg raw "$metrics" \
        --arg repo "$repo" --arg branch "$branch" --arg subcommand "$subcommand" --arg agent "$AGENT" \
        --arg access "$access" --arg status "${status:-environment_error}" --arg reason "$reason" \
        --arg exit_code "$exit_code" --arg worker_exit_code "$WORKER_EXIT_CODE" \
        --arg container "$CONTAINER_STATE" --argjson built "$IMAGE_BUILT" --arg session "$session" '
        def optional: if . == "" then null else . end;
        def code: if . == "" then null else tonumber end;
        (($raw | fromjson? | objects) // {}) as $m |
        def metric: if type == "number" and . >= 0 and . == floor then . else null end;
        {schema: $schema, ts: $ts, duration_sec: $duration, repo: ($repo | optional), branch: ($branch | optional),
         subcommand: $subcommand, worker_agent: (if $agent | IN("claude", "codex", "agy") then $agent else null end),
         approved: ($access == "writable"), status: $status, error_reason: ($reason | optional),
         exit_code: ($exit_code | code), worker_exit_code: ($worker_exit_code | code),
         container_state: ($container | optional), image_built: $built, parent_session: ($session | optional),
         worker_session_id: (if $id | test($uuid) then $id else null end),
         turns: ($m.turns | metric), input_tokens: ($m.input_tokens | metric),
         cache_read_tokens: ($m.cache_read_tokens | metric), cache_write_tokens: ($m.cache_write_tokens | metric),
         output_tokens: ($m.output_tokens | metric), peak_context_tokens: ($m.peak_context_tokens | metric),
         compacted: (if ($m.compacted | type) == "boolean" then $m.compacted else null end)}')" \
        || return 1
    log="${CLAUDE_CODE_KIT_WORKER_LOG:-${CLAUDE_CODE_KIT_STATE_HOME:-${XDG_STATE_HOME:-$HOME/.local/state}/claude-code-kit}/container-worker/runs.jsonl}"
    # One short append per run, so that parallel runs cannot mix their lines.
    (umask 077 && mkdir -p "$(dirname "$log")" && printf '%s\n' "$line" >>"$log")
}

# A run that cannot be logged keeps its result: only a warning is printed.
finish() {
    local exit_code=$?
    record_run "$exit_code" 2>/dev/null \
        || printf 'container-worker.sh: warning: this run could not be added to the run log\n' >&2 || true
    [ -z "$WORK_DIR" ] || cleanup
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

# Docker protects the target, but the writable parent still permits unlink (#802).
# Leave the link available to host sessions, then check it once the worker has stopped.
check_toolkit_link() {
    local path=$1 original=$2
    if [[ -L "$path" ]]; then
        [[ "$(readlink "$path" && printf .)" != "$original" ]] || return 0
        unlink "$path" || { echo '.toolkit changed; cannot remove replacement link'; return; }
    elif [[ -e "$path" ]]; then
        echo '.toolkit changed; non-link replacement left in place, restore manually'
        return
    fi
    # Strip only readlink's newline and the sentinel preserving trailing newlines.
    if ln -s "${original%$'\n'.}" "$path"; then
        echo '.toolkit changed; original link restored'
    else
        echo '.toolkit changed; restore failed'
    fi
}

run_worker() {
    local original_link="" link_error=""
    local access=$1 prompt_file=$2 exit_code=0 status removal started_at elapsed answer completed=no
    local default_timeout=$DEFAULT_TIMEOUT_SECONDS timeout_seconds worker_tmp github_options=()
    [ -z "$REVIEW_DIR" ] || default_timeout=$DEFAULT_REVIEW_TIMEOUT_SECONDS
    timeout_seconds="${CLAUDE_CODE_KIT_WORKER_TIMEOUT:-$default_timeout}"

    [ -f "$prompt_file" ] || die "prompt file not found: $prompt_file"
    [[ "$timeout_seconds" =~ ^[1-9][0-9]*$ ]] || die 'CLAUDE_CODE_KIT_WORKER_TIMEOUT must be a positive integer'
    resolve_repository
    if [ -n "$REVIEW_DIR" ]; then
        ! is_too_broad "$REVIEW_DIR" || die "review directory is too broad to mount: $REVIEW_DIR"
        # Docker creates the parents of a bind mount as root. The review directory is below
        # $WORKER_TMP_ROOT, so the worker could not create its usual temp directory there.
        worker_tmp=/tmp
    else
        # Self-hosting guard: never run directly in $TOOLKIT_ROOT, where unreviewed edits to
        # components/ would take effect immediately on the host (issue #667). A review cannot edit.
        [ "$REPO_ROOT" != "$TOOLKIT_ROOT" ] \
            || die 'refusing to run in the toolkit repository itself; use a linked git worktree'
        [ -e "$REPO_ROOT/.toolkit/commands/task.md" ] \
            || die "the toolkit is not installed in this repository (.toolkit); run install.sh"
        worker_tmp="$WORKER_TMP_ROOT/$WORKER_KIT_SESSION_ID/$REPO_KEY"
    fi
    [ "$IS_LINKED_WORKTREE" = yes ] || [ -d "$REPO_ROOT/.git" ] \
        || die 'submodules and separate git directories are not supported; use a normal checkout or linked worktree'
    [ "$access" != writable ] || require_approval
    ensure_image
    require_free_slot "$access"
    # A review reads untrusted PR data, so it gets no token.
    [ -n "$REVIEW_DIR" ] || resolve_gh_token
    # Docker's own log would keep the output from before the redaction, and may forward it to a log
    # collector. The attached client still gets the output.
    [ -z "$WORKER_GH_TOKEN" ] || github_options=(--env GH_TOKEN --log-driver none)

    WORK_DIR="$(mktemp -d)"
    trap on_signal INT TERM HUP
    collect_mounts "$access"
    # Share only this worktree's recorded paths across the session boundary (#808).
    local snapshot="$WORK_DIR/links" destination=/run/claude-code-kit-links
    if [[ -z "$REVIEW_DIR" && "$IS_LINKED_WORKTREE" == yes && "$TARGET_DIR" == "$REPO_ROOT" &&
          -f "$PARENT_MANIFEST" && ! -L "$PARENT_MANIFEST" ]]; then
        printf '%s\n' "$REPO_ROOT" > "$snapshot"
        cat "$PARENT_MANIFEST" >> "$snapshot"
        chmod 444 "$snapshot"
        MOUNTS+=(--mount "type=bind,src=$snapshot,dst=$destination,readonly"
                 --env "CLAUDE_CODE_KIT_WORKER_MANIFEST=$destination")
    fi
    if [[ "$access" == writable && -L "$REPO_ROOT/.toolkit" ]]; then
        original_link="$(readlink "$REPO_ROOT/.toolkit" && printf .)"
    fi
    {
        if [[ $subcommand == resume ]]; then
            # Conversation context survives the container, shell state does not (#827).
            printf '%s\n' '# Fresh shell: previous variables and functions (including tool helpers) are gone. Recover values and redefine helpers before use.'
        fi
        cat "$prompt_file"
    } | "${AGENT_INPUT[@]}" >"$WORK_DIR/in"

    # The identity goes to the container's global config: GIT_AUTHOR_* would also override the
    # identities that a repository's own tests set up.
    # shellcheck disable=SC2016 # expanded by the shell inside the container
    local entry='
        mkdir -p "$TMPDIR" || exit 1
        [ -z "$WORKER_GIT_NAME" ] || git config --global user.name "$WORKER_GIT_NAME"
        [ -z "$WORKER_GIT_EMAIL" ] || git config --global user.email "$WORKER_GIT_EMAIL"
        [ -z "$WORKER_GIT_HOOKS" ] || git config --global core.hooksPath "$WORKER_GIT_HOOKS"
        unset WORKER_GIT_NAME WORKER_GIT_EMAIL WORKER_GIT_HOOKS
        limit=$1; shift
        exec timeout --kill-after=30 "$limit" "$@"'

    # Only the resumed implementation is measured. A new writable conversation (a Phase 3 fix) has no ID
    # yet and is not recorded, so task-manager.md marks such an implementation as changed (issue #768).
    local history=()
    if [[ "$access" == writable && "$AGENT" == codex && -n "$SESSION_ID" ]]; then
        history=(python3 -IB "$TOOLKIT_ROOT/components/scripts/implementation-history.py"
            --session "$SESSION_ID" --volume "$AGENT_VOLUME" --image "$(image_name)")
        "${history[@]}" before || echo 'History unavailable; replay disabled' >&2
    fi
    started_at=$SECONDS
    metric_start="$(date -u +%Y-%m-%dT%H:%M:%S.%6NZ)" || metric_start=""
    # Run in the background: bash handles a trap during `wait`, but not during a foreground command.
    # Docker takes the value of GH_TOKEN from its own environment, so that `ps` does not show it.
    GH_TOKEN="$WORKER_GH_TOKEN" docker run --rm -i --init --cidfile "$WORK_DIR/cid" --name "$CONTAINER_NAME" \
        --cap-drop ALL --security-opt no-new-privileges \
        --mount "type=volume,src=$AGENT_VOLUME,dst=/opt/worker/$AGENT_CONFIG_DIR" \
        "${MOUNTS[@]}" --workdir "$REPO_ROOT" \
        --env "WORKER_GIT_NAME=$(git -C "$REPO_ROOT" config user.name || true)" \
        --env "WORKER_GIT_EMAIL=$(git -C "$REPO_ROOT" config user.email || true)" \
        --env "WORKER_GIT_HOOKS=$(git config --global --type=path core.hooksPath || true)" \
        --env CLAUDE_CODE_KIT_CONTAINER_WORKER=1 \
        --env "CLAUDE_CODE_KIT_SESSION_ID=$WORKER_KIT_SESSION_ID" \
        --env "TMPDIR=$worker_tmp" \
        ${github_options[@]+"${github_options[@]}"} \
        "$(image_name)" bash -c "$entry" worker "$timeout_seconds" "${AGENT_COMMAND[@]}" \
        <"$WORK_DIR/in" >"$WORK_DIR/out" 2>"$WORK_DIR/err" &
    DOCKER_PID=$!
    [ "$INTERRUPTED" = no ] || on_signal # a signal that arrived before the PID was known
    while :; do
        exit_code=0
        wait "$DOCKER_PID" || exit_code=$?
        # A trapped signal ends `wait` early; keep waiting until the client has really exited.
        kill -0 "$DOCKER_PID" 2>/dev/null || break
    done
    elapsed=$((SECONDS - started_at))
    metric_end="$(date -u +%Y-%m-%dT%H:%M:%S.%6NZ)" || metric_end=""
    if [[ ${#history[@]} -gt 0 ]]; then
        "${history[@]}" after --seconds "$elapsed" || echo 'History incomplete; replay disabled' >&2
    fi
    removal="$(remove_container)"
    if [[ -n "$original_link" ]]; then
        link_error="$(check_toolkit_link "$REPO_ROOT/.toolkit" "$original_link")"
    fi

    [ -n "$SESSION_ID" ] || SESSION_ID="$("${AGENT}_session_id" "$WORK_DIR/out")"
    if answer="$("${AGENT}_answer" "$WORK_DIR/out" "$SESSION_ID")"; then completed=yes; fi
    answer="$(redact_gh_token <<<"$answer")"
    if [[ -n "$link_error" ]]; then
        status=failed
        answer="$link_error"
    elif [ "$INTERRUPTED" = yes ]; then
        status=interrupted
    elif [ "$exit_code" -eq "$TIMEOUT_EXIT_CODE" ]; then
        status=timeout
    elif [ "$exit_code" -eq "$KILLED_EXIT_CODE" ] && [ "$elapsed" -ge "$timeout_seconds" ]; then
        # `timeout --kill-after` ends this way; before the limit it is another kill, such as OOM.
        status=timeout
    elif [ "$exit_code" -eq 0 ] && [ "$completed" = yes ]; then
        status=ok
    else
        status=failed
    fi

    # Set before anything is printed, so that a closed stdout cannot hide the outcome from the log.
    WORKER_EXIT_CODE=$exit_code
    case "$removal" in
        removed) CONTAINER_STATE=removed ;;
        'LEFT BEHIND'*) CONTAINER_STATE=left_behind ;;
        *) CONTAINER_STATE=unknown ;;
    esac
    ERROR_REASON=""
    if [ "$status" = failed ]; then
        if [ "$exit_code" -eq "$DOCKER_ERROR_EXIT_CODE" ]; then
            ERROR_REASON=container_start
        elif [ -n "$answer" ]; then
            ERROR_REASON=agent_error
        else
            ERROR_REASON=no_result
        fi
    fi
    RUN_STATUS=$status

    printf 'worker_status: %s\nworker_agent: %s\nsession_id: %s\ncontainer: %s\n---\n' \
        "$status" "$AGENT" "${SESSION_ID:-unknown}" "$removal"
    if [ -n "$answer" ]; then
        printf '%s\n' "$answer"
    else
        printf 'no worker result (exit code %s)\n' "$exit_code"
        # One event can hold the whole output of a command. The token goes first: a cut could leave a
        # part of it that no longer matches.
        tail -n 20 "$WORK_DIR/out" "$WORK_DIR/err" | redact_gh_token | cut -c1-500
    fi
    case "$status" in
        ok) return 0 ;;
        interrupted) exit 130 ;;
        *) exit 1 ;;
    esac
}

approval_step() {
    local result code=0
    result=$(bash "$TOOLKIT_ROOT/components/scripts/verify-session-approved.sh" "$@") || code=$?
    printf '%s\n' "$result" >&2
    (( code == 0 )) || exit "$code"
    [[ $result != *$'\n'* && ( $result == OK || $result == 'OK: '?* ) ]] ||
        die "unexpected approval result (${1:-verify})"
}

resume_approved() {
    local usage='resume-approved --agent <agent> <session-id> <prompt-file> (parent | reapproved | work[-multi] <issue> <base> [--changed] [--save-input])'
    [[ $# -ge 5 && $1 == --agent && $3 =~ $UUID_PATTERN && -f $4 && -r $4 ]] || die "$usage"
    local agent_name=$2 id=$3 prompt=$4
    select_agent "$agent_name"
    shift 4
    local -a begin=()
    case "$1" in
        parent|reapproved) [[ $# == 1 ]] || die "$usage" ;;
        work|work-multi)
            [[ $# -ge 3 && $2 =~ ^[1-9][0-9]*$ && $3 =~ ^[0-9a-f]{40}$ ]] || die "$usage"
            begin=(--entry "$1" --session "$id" --agent "$agent_name" --issue "$2" --base "$3")
            shift 3
            if [[ ${1:-} == --changed ]]; then begin+=("$1"); shift; fi
            if [[ ${1:-} == --save-input ]]; then begin+=("$1"); shift; fi
            [[ $# == 0 ]] || die "$usage"
            ;;
        *) die "$usage" ;;
    esac

    # amend stays a separate permission request. A released scope rejects another verify.
    approval_step
    approval_step release
    if (( ${#begin[@]} )); then
        python3 -IB "$TOOLKIT_ROOT/components/scripts/implementation-history.py" begin "${begin[@]}" ||
            echo 'Implementation history unavailable. Do not replay this run.' >&2
    fi
    exec bash "$SCRIPT_PATH" resume --agent "$agent_name" --approved "$id" "$prompt"
}

subcommand="${1:-}"
[ $# -eq 0 ] || shift
if [[ $subcommand == resume-approved ]]; then
    resume_approved "$@"
fi
agent=claude
[ "$subcommand" != review ] || agent=agy
access='readonly'
case "$subcommand" in
    start|resume|review)
        SECONDS=0
        RUN_STARTED_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
        trap finish EXIT
        ;;
esac
while [[ "${1:-}" == --* ]]; do
    case "$subcommand:$1" in
        build:--agent|login:--agent|start:--agent|resume:--agent|review:--agent)
            [ $# -ge 2 ] || die "$USAGE"
            agent=$2
            shift 2
            ;;
        start:--approved|resume:--approved)
            access=writable
            shift
            ;;
        *) die "$USAGE" ;;
    esac
done
select_agent "$agent"

# Checked after the arguments, so that the run log can name the agent.
command -v docker >/dev/null 2>&1 || die_because docker_unavailable 'docker not found'
command -v jq >/dev/null 2>&1 || die 'jq not found'

case "$subcommand:$#" in
    build:0) build_image ;;
    login:0) login ;;
    stop:0) stop_workers ;;
    start:1)
        "${AGENT}_start"
        run_worker "$access" "$1"
        ;;
    resume:2)
        [[ "$1" =~ $UUID_PATTERN ]] || die 'resume needs the session_id printed by start'
        SESSION_ID=$1
        "${AGENT}_resume" "$SESSION_ID"
        run_worker "$access" "$2"
        ;;
    review:2)
        [ -d "$1" ] || die "review directory not found: $1"
        REVIEW_DIR="$(realpath -- "$1")"
        "${AGENT}_review" "$REVIEW_DIR"
        run_worker readonly "$2"
        ;;
    *) die "$USAGE" ;;
esac
