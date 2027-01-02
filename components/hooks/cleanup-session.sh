#!/bin/bash
# Stop hook: delete the current AI session approval state once the workflow reports complete.
# Stop fires at the end of every turn, so state that /task keeps across turns (session-approved,
# its verification marker, the delivery snapshot) is removed only when the turn ends with
# [workflow-status:complete]; any other Stop leaves it in place.
set -euo pipefail

payload=$(cat)

HOOK_INVOKED_PATH="${BASH_SOURCE[0]}"
_SCRIPT="$HOOK_INVOKED_PATH"
[ -L "$_SCRIPT" ] && _SCRIPT="$(readlink "$_SCRIPT")"
REPO_DIR="$(cd "$(dirname "$_SCRIPT")/../.." && pwd)"

# shellcheck source=components/hooks/lib/session-id.sh
. "${REPO_DIR}/components/hooks/lib/session-id.sh"
# shellcheck source=components/hooks/lib/workflow-status.sh
. "${REPO_DIR}/components/hooks/lib/workflow-status.sh"

# Only a completed workflow ends the approval state; mid-workflow Stops must leave it intact
# because the delivery snapshot captured at approval cannot be re-captured later. Relying on
# an AI-written [workflow-status:complete] line is fail-closed: spoofing it only deletes
# approval state, and omitting it only delays cleanup (issue #539).
[ "$(workflow_stop_state "$payload")" = complete ] || exit 0

STATE_ROOT="${CLAUDE_CODE_KIT_STATE_HOME:-${XDG_STATE_HOME:-${HOME}/.local/state}/claude-code-kit}"
SESSION_ID="$(session_id_resolve "$payload")"

# Session state is per repository (sessions/<sid>/<repo-key>/), so a stop
# removes the whole <sid> state tree. SESSION_TMP_DIR is NOT deleted on Stop because Stop
# fires between chained skills (/task -> /docs-sync -> /git-pr) that hand off files there
# (#169); completed workflow runs delete it via scripts/cleanup-session-tmp.py, while failed
# or interrupted runs leave it for investigation and OS /tmp policy (#843). Symlinks are never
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
