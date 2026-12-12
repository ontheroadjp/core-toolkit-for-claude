#!/usr/bin/env bash
# Hook helper: set a status emoji prefix on the current tmux window title.
# Usage: tmux-agent-status.sh <emoji>
#        tmux-agent-status.sh auto   (pick the emoji from the hook JSON on stdin)
# Called by Claude Code / Codex hooks.
# Silently exits when not running inside tmux.
#
# `auto` mirrors the icons notify-slack.sh puts in its Slack titles, except that
# working (🔵) and a plain response end (✅) keep their tmux icons:
#   Notification: elicitation_dialog / elicitation_url_dialog / agent_needs_input => 💬, others => 🔔
#   Stop: [workflow-status:approval] => 🔔, answer => 💬, subagent => ⏳, complete => ✅,
#         no status line => ✅; a running/pending subagent turns complete (or no status) into ⏳
# The Stop state comes from lib/workflow-status.sh (shared with cleanup-session.sh); notify-slack.sh keeps its own parser.

set -euo pipefail

EMOJI="${1:-}"
[[ -z "${TMUX:-}" ]] && exit 0

if [[ "$EMOJI" == "auto" ]]; then
    command -v jq >/dev/null 2>&1 || exit 0
    SCRIPT_PATH="${BASH_SOURCE[0]}"
    if [[ -L "$SCRIPT_PATH" ]]; then
        LINK_TARGET="$(readlink "$SCRIPT_PATH")"
        case "$LINK_TARGET" in
            /*) SCRIPT_PATH="$LINK_TARGET" ;;
            *) SCRIPT_PATH="$(dirname "$SCRIPT_PATH")/$LINK_TARGET" ;;
        esac
    fi
    WORKFLOW_STATUS_LIB="$(cd "$(dirname "$SCRIPT_PATH")" && pwd)/lib/workflow-status.sh"
    [[ -f "$WORKFLOW_STATUS_LIB" ]] || exit 0
    # shellcheck source=components/hooks/lib/workflow-status.sh
    . "$WORKFLOW_STATUS_LIB"
    PAYLOAD=$(cat)
    case "$(printf '%s' "$PAYLOAD" | jq -r '.hook_event_name // empty' 2>/dev/null)" in
        Notification)
            case "$(printf '%s' "$PAYLOAD" | jq -r '.notification_type // empty')" in
                elicitation_dialog|elicitation_url_dialog|agent_needs_input) EMOJI="💬" ;;
                *) EMOJI="🔔" ;;
            esac
            ;;
        Stop)
            case "$(workflow_stop_state "$PAYLOAD")" in
                approval) EMOJI="🔔" ;;
                answer) EMOJI="💬" ;;
                subagent) EMOJI="⏳" ;;
                *) EMOJI="✅" ;;
            esac
            ;;
        *) exit 0 ;;
    esac
fi

TARGET=()
if [[ -n "${TMUX_PANE:-}" ]]; then
    TARGET=(-t "$TMUX_PANE")
fi

CURRENT=$(tmux display-message "${TARGET[@]}" -p '#W' 2>/dev/null) || exit 0

CLEAN="$CURRENT"
while :; do
    PREVIOUS="$CLEAN"
    case "$CLEAN" in
        "✅ "*) CLEAN="${CLEAN#"✅ "}" ;;
        "🔵 "*) CLEAN="${CLEAN#"🔵 "}" ;;
        "🔴 "*) CLEAN="${CLEAN#"🔴 "}" ;;
        "🔔 "*) CLEAN="${CLEAN#"🔔 "}" ;;
        "💬 "*) CLEAN="${CLEAN#"💬 "}" ;;
        "⏳ "*) CLEAN="${CLEAN#"⏳ "}" ;;
    esac
    [[ "$CLEAN" == "$PREVIOUS" ]] && break
done

if [[ -z "$EMOJI" ]]; then
    tmux rename-window "${TARGET[@]}" "${CLEAN}" >/dev/null 2>&1 || exit 0
else
    tmux rename-window "${TARGET[@]}" "${EMOJI} ${CLEAN}" >/dev/null 2>&1 || exit 0
fi
exit 0
