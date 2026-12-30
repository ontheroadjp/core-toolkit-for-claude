#!/bin/bash
# Resolves session-scoped filesystem paths for commands/*.md workflows.
#
# Invoked directly (not sourced) so that commands/*.md can obtain an
# absolute path with a single plain command line containing no brace
# expansion (${VAR}) and no command-substitution-into-assignment ($(...)).
# Both constructs are unconditionally rejected by the Claude Code harness's
# worktree-isolation guard when running inside a worktree-isolated session
# (issue #316), regardless of what the command actually does.
#
# Usage: session-paths.sh <session-approved|session-verified|delivery-snapshot|session-tmp-dir|approved-scope>
set -euo pipefail

_SCRIPT="${BASH_SOURCE[0]}"
[ -L "$_SCRIPT" ] && _SCRIPT="$(readlink "$_SCRIPT")"
SCRIPT_DIR="$(cd "$(dirname "$_SCRIPT")" && pwd)"

# shellcheck source=components/hooks/lib/session-id.sh
. "${SCRIPT_DIR}/session-id.sh"

SESSION_TMP_ROOT="${CLAUDE_CODE_KIT_TMP_ROOT:-/tmp/claude-code-kit}"
SESSION_ID=""

# Session state is per repository (issue #515): the repo is resolved from the
# current directory. Outside a git repository there is no state path, so the
# script exits 1 and callers skip the session-approved / tmp-dir step.
# Call resolve_session_id first when the path contains the key: the key of a
# linked worktree depends on the session (issue #759).
resolve_repo_key() {
    REPO_KEY="$(session_repo_key_resolve "$PWD" "$SESSION_ID" "$SESSION_TMP_ROOT" || true)"
    if [ -z "$REPO_KEY" ]; then
        echo "session-paths.sh: current directory is not inside a git repository" >&2
        exit 1
    fi
}

# The process-<PPID> fallback changes with every call, so state saved under it is never found
# again: a verified approval would look missing (issue #658). Fail with the remedy instead.
resolve_session_id() {
    SESSION_ID="$(session_id_resolve "")"
    case "$SESSION_ID" in
        process-*)
            echo "session-paths.sh: no stable session id; set CLAUDE_CODE_KIT_SESSION_ID to one fixed value for the whole session" >&2
            exit 1
            ;;
    esac
}

case "${1:-}" in
    session-approved)
        if [ -n "${CLAUDE_CODE_KIT_SESSION_APPROVED_FILE:-}" ]; then
            printf '%s\n' "$CLAUDE_CODE_KIT_SESSION_APPROVED_FILE"
        else
            SESSION_DIR="${CLAUDE_CODE_KIT_SESSION_DIR:-}"
            [ -n "$SESSION_DIR" ] || resolve_session_id
            resolve_repo_key
            if [ -z "$SESSION_DIR" ]; then
                STATE_ROOT="${CLAUDE_CODE_KIT_STATE_HOME:-${XDG_STATE_HOME:-${HOME}/.local/state}/claude-code-kit}"
                SESSION_DIR="${STATE_ROOT}/sessions/${SESSION_ID}/${REPO_KEY}"
            fi
            printf '%s\n' "${SESSION_DIR}/session-approved"
        fi
        ;;
    session-verified)
        # Verification marker (issue #516): always sits beside session-approved.
        "$0" session-approved | sed 's/$/.verified/'
        ;;
    delivery-snapshot)
        # Delivery-target snapshot (issue #517): beside the marker, so the hook's marker
        # path protection (blocked Write / prompted Edit) also covers it.
        "$0" session-verified | sed 's/$/.delivery-snapshot/'
        ;;
    approved-scope)
        # Phase 1 approved-scope block written by the AI before running the verifier.
        "$0" session-tmp-dir | sed 's|$|/approved-scope.txt|'
        ;;
    session-tmp-dir)
        resolve_session_id
        resolve_repo_key
        printf '%s\n' "${SESSION_TMP_ROOT}/${SESSION_ID}/${REPO_KEY}"
        ;;
    *)
        echo "usage: session-paths.sh <session-approved|session-verified|delivery-snapshot|session-tmp-dir|approved-scope>" >&2
        exit 1
        ;;
esac
