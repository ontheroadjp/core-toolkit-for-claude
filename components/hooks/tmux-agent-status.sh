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
#
# TEMPORARY DIAGNOSTIC (issue #543, remove once the cause is found): with TMUX_AGENT_STATUS_DEBUG=1 each
# rename is logged to <toolkit repo>/diagnostics/tmux-agent-status/debug.log. The directory is gitignored and machine-local (create it by hand); see its README.md.

set -euo pipefail

EMOJI="${1:-}"
ARG="$EMOJI"
[[ -z "${TMUX:-}" ]] && exit 0

# TEMPORARY DIAGNOSTIC (issue #543): best-effort, never affects the rename. Does nothing unless
# TMUX_AGENT_STATUS_DEBUG=1 and the diagnostic directory already exists next to the real script.
debug_log() {
    [[ "${TMUX_AGENT_STATUS_DEBUG:-}" == "1" ]] || return 0
    local real dir log target parent
    real=$(readlink -f "${BASH_SOURCE[0]}") || return 0
    dir="$(dirname "$real")/../../diagnostics/tmux-agent-status"
    [[ -d "$dir" ]] || return 0
    log="$dir/debug.log"
    target=$(tmux display-message "${TARGET[@]}" -p '#{window_index}:#{window_name} (#{window_id})' 2>/dev/null) || target="<unavailable>"
    parent=$(ps -o comm= -p "$PPID" 2>/dev/null) || parent="<unknown>"
    printf 'ts=%s tmux_pane=%s target_pane=%s target="%s" ppid=%s parent="%s" cwd="%s" arg="%s" emoji="%s"\n' \
        "$(date '+%Y-%m-%dT%H:%M:%S%z')" "${TMUX_PANE:-<unset>}" "${TARGET[1]:-none}" "$target" \
        "$PPID" "$parent" "$PWD" "$ARG" "$EMOJI" >>"$log" || return 0
    # Keep the file small: past about 100KB, drop the oldest lines.
    if [[ "$(wc -c <"$log")" -gt 102400 ]]; then
        tail -n 300 "$log" >"$log.tmp" && mv "$log.tmp" "$log"
    fi
}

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

# Pin tmux queries/renames to the pane that invoked the hook so multi-client/session setups
# do not overwrite whichever window happens to be active.
TARGET=()
if [[ -n "${TMUX_PANE:-}" ]]; then
    TARGET=(-t "$TMUX_PANE")
fi

CURRENT=$(tmux display-message "${TARGET[@]}" -p '#W' 2>/dev/null) || exit 0

# Loop to collapse stacked prefixes (e.g. "🔴 ✅ zsh") back to one; keep "🔴 " in the list
# to strip prefixes left by older or Codex hook registrations.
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

debug_log 2>/dev/null || true

# Status display is auxiliary; swallow tmux failures so they never block AI tool execution.
if [[ -z "$EMOJI" ]]; then
    tmux rename-window "${TARGET[@]}" "${CLEAN}" >/dev/null 2>&1 || exit 0
else
    tmux rename-window "${TARGET[@]}" "${EMOJI} ${CLEAN}" >/dev/null 2>&1 || exit 0
fi
exit 0
