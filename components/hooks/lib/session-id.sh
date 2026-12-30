#!/bin/bash
# Shared session ID resolution helpers for hooks/auto-approve-readonly.sh and hooks/cleanup-session.sh.

session_id_sanitize() {
    printf '%s' "$1" | tr -c 'A-Za-z0-9._-' '_'
}

session_id_hash_key() {
    local key="$1"
    if command -v sha256sum >/dev/null 2>&1; then
        printf '%s' "$key" | sha256sum | cut -c1-16
    else
        printf '%s' "$key" | cksum | awk '{print $1}'
    fi
}

# True when the running hook script was started through a Codex install path
# (.codex/hooks/<name>.sh, the same test auto-approve-readonly.sh uses). CODEX_THREAD_ID
# is not passed to hook processes, so the invoked path is the only reliable signal;
# install-method-dependent env vars (e.g. CODEX_MANAGED_BY_NPM) are avoided, and a miss
# fails safe by keeping the raw ID rather than colliding across sessions (issue #541).
session_id_is_codex_hook() {
    case "$0" in
        .codex/hooks/*|*/.codex/hooks/*) return 0 ;;
    esac
    return 1
}

# Resolves the current session id. $1 is an optional raw PreToolUse/Stop hook payload
# JSON string; omit it when calling from a context with no hook payload.
#
# Priority:
#   1. CLAUDE_CODE_KIT_SESSION_ID    - explicit id; also the entry point for a parent agent
#                                      that gives its shells no session id, such as agy (issue #658)
#   2. CLAUDE_CODE_SESSION_ID        - Claude Code's own session id env var, present in
#                                      both the hook process and any Bash-tool-invoked shell
#   3. payload.session_id            - hook payload (hook context only); in a Codex hook
#                                      (see session_id_is_codex_hook) it is hashed to
#                                      codex-<hash> so it matches step 5 on the Bash-tool side
#   4. hash of payload.transcript_path (hook context only)
#   5. hash of CODEX_THREAD_ID       - Codex CLI
#   6. process-<PPID> fallback (weak; hook and Bash-tool shells have different PPIDs so
#                               this can never match across sides — callers treat as unresolved,
#                               and session-paths.sh refuses it)
session_id_resolve() {
    local payload="${1:-}" session_id transcript_path
    session_id="${CLAUDE_CODE_KIT_SESSION_ID:-}"
    [ -z "$session_id" ] && session_id="${CLAUDE_CODE_SESSION_ID:-}"
    if [ -z "$session_id" ] && [ -n "$payload" ]; then
        session_id=$(printf '%s' "$payload" | jq -r '.session_id // empty')
        # A Codex hook gets no CODEX_THREAD_ID, but payload.session_id equals it and the
        # Bash tool names its state codex-<hash(CODEX_THREAD_ID)>; match that name (issue #541).
        if [ -n "$session_id" ] && session_id_is_codex_hook; then
            session_id="codex-$(session_id_hash_key "$session_id")"
        fi
    fi
    if [ -z "$session_id" ] && [ -n "$payload" ]; then
        transcript_path=$(printf '%s' "$payload" | jq -r '.transcript_path // empty')
        [ -n "$transcript_path" ] && session_id="transcript-$(session_id_hash_key "$transcript_path")"
    fi
    if [ -z "$session_id" ] && [ -n "${CODEX_THREAD_ID:-}" ]; then
        session_id="codex-$(session_id_hash_key "${CODEX_THREAD_ID}")"
    fi
    if [ -z "$session_id" ]; then
        session_id="process-${PPID:-$$}"
    fi
    session_id_sanitize "$session_id"
}

# Resolves the per-repository key <basename>-<hash8> for the repository that
# contains directory $1 (issue #515). The key is derived from the absolute
# `git rev-parse --show-toplevel` path, so two repositories in one session get
# distinct session state. Prints nothing and returns non-zero when $1 is empty,
# is not a directory, or is not inside a git repository; callers must then
# fall back to the normal confirmation prompt instead of consulting any state.
repo_key_resolve() {
    local cwd="${1:-}" root base hash
    [ -n "$cwd" ] && [ -d "$cwd" ] || return 1
    root=$(git -C "$cwd" rev-parse --show-toplevel 2>/dev/null) || return 1
    [ -n "$root" ] || return 1
    base=$(session_id_sanitize "$(basename "$root")")
    hash=$(session_id_hash_key "$root" | cut -c1-8)
    printf '%s-%s' "$base" "$hash"
}

# Resolves the key under which session $2 keeps its state for directory $1; $3 is the root of the
# session tmp dirs. This is repo_key_resolve, except in the linked worktree that /work-multi made
# for this session: its state belongs to the main checkout, where the parent wrote work-dir.txt
# (issue #759). Without that exact match the worktree keeps its own key, so that an approval never
# reaches an unrelated worktree. Fails like repo_key_resolve.
session_repo_key_resolve() {
    local cwd="${1:-}" session_id="${2:-}" tmp_root="${3:-}" key root common_dir main_key record work_dir
    key=$(repo_key_resolve "$cwd") || return 1
    main_key=""
    # .git is a file in a linked worktree. It is looked up without git, because the hook gets here on
    # every tool call and a normal checkout must need no git call beyond the one above.
    root=$(cd "$cwd" && pwd -P)
    while [ -n "$root" ] && [ ! -e "$root/.git" ]; do root=${root%/*}; done
    # A worker's TMPDIR is keyed by the worktree (issue #675), so its session never leaves that key.
    if [ -n "$session_id" ] && [ "$session_id" != container-worker ] && [ -f "$root/.git" ] \
        && common_dir=$(git -C "$root" rev-parse --git-common-dir 2>/dev/null) \
        && [ "${common_dir##*/}" = .git ]; then
        # Fails for a bare repository, even one named .git: it has no checkout.
        main_key=$(repo_key_resolve "${common_dir%/.git}") || main_key=""
    fi
    record="$tmp_root/$session_id/$main_key/work-dir.txt"
    if [ -n "$main_key" ] && [ -f "$record" ] && [ ! -L "$record" ]; then
        # $(...) drops every final newline; the added character keeps them, so that only the one that
        # ends the line is removed and a blank second line is still seen.
        work_dir=$(cat "$record" && printf x)
        work_dir=${work_dir%x}
        work_dir=${work_dir%$'\n'}
        case "$work_dir" in
            *$'\n'*) ;;
            /*)
                if [ -d "$work_dir" ] && [ "$(cd "$work_dir" && pwd -P)" = "$root" ]; then
                    key=$main_key
                fi
                ;;
        esac
    fi
    printf '%s' "$key"
}
