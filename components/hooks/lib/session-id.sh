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
