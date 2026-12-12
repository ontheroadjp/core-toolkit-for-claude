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
# The state names are duplicated from notify-slack.sh on purpose: the hooks stay independent.

set -euo pipefail

EMOJI="${1:-}"
[[ -z "${TMUX:-}" ]] && exit 0

if [[ "$EMOJI" == "auto" ]]; then
    command -v jq >/dev/null 2>&1 || exit 0
    EMOJI=$(jq -r '
        def status_state:
            ((.last_assistant_message | strings // "") | gsub("\r"; "") | split("\n")
             | map(select(test("\\S"))) | last // "") as $line
            | ([$line | capture("^\\[workflow-status:(?<state>approval|answer|subagent|complete)\\] (?<summary>[^\\r\\n]+)$")][0].state);
        def child_pending:
            any(.background_tasks | arrays | .[];
                objects | .type == "subagent" and (.status == "running" or .status == "pending"));
        if .hook_event_name == "Notification" then
            if (.notification_type | IN("elicitation_dialog", "elicitation_url_dialog", "agent_needs_input"))
            then "💬" else "🔔" end
        elif .hook_event_name == "Stop" then
            status_state as $state
            | if child_pending and ($state == null or $state == "complete") then "⏳"
              else {approval: "🔔", answer: "💬", subagent: "⏳", complete: "✅"}[$state // ""] // "✅" end
        else "" end
    ' 2>/dev/null) || exit 0
    [[ -z "$EMOJI" ]] && exit 0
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
