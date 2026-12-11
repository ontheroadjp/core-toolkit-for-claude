#!/bin/bash
# Stop hook: delete the current AI session approval file and temp directory
set -euo pipefail

payload=$(cat)

HOOK_INVOKED_PATH="${BASH_SOURCE[0]}"
_SCRIPT="$HOOK_INVOKED_PATH"
[ -L "$_SCRIPT" ] && _SCRIPT="$(readlink "$_SCRIPT")"
REPO_DIR="$(cd "$(dirname "$_SCRIPT")/../.." && pwd)"

# shellcheck source=components/hooks/lib/session-id.sh
. "${REPO_DIR}/components/hooks/lib/session-id.sh"

STATE_ROOT="${CLAUDE_CODE_KIT_STATE_HOME:-${XDG_STATE_HOME:-${HOME}/.local/state}/claude-code-kit}"
SESSION_ID="$(session_id_resolve "$payload")"

# Session state is per repository (sessions/<sid>/<repo-key>/), so a stop
# removes the whole <sid> state tree. The tmp tree is left to OS /tmp policy (#169). Symlinks are never
# followed: a symlinked <sid> entry is unlinked, not recursed into.
remove_session_tree() {
    local root="$1" dir="$2"
    [ -n "$SESSION_ID" ] || return 0
    case "$dir" in
        "$root"/?*) ;;
        *) return 0 ;;
    esac
    if [ -L "$dir" ]; then
        rm -f "$dir"
    elif [ -d "$dir" ]; then
        rm -rf "$dir"
    fi
}

if [ -n "${CLAUDE_CODE_KIT_SESSION_APPROVED_FILE:-}" ]; then
    [ -f "$CLAUDE_CODE_KIT_SESSION_APPROVED_FILE" ] && rm -f "$CLAUDE_CODE_KIT_SESSION_APPROVED_FILE"
fi
remove_session_tree "${STATE_ROOT}/sessions" "${CLAUDE_CODE_KIT_SESSION_DIR:-${STATE_ROOT}/sessions/${SESSION_ID}}"
exit 0
