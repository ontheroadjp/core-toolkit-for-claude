#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="${REPO_DIR}/components/hooks/tmux-agent-status.sh"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

# Fake tmux: `display-message -p '#W'` prints $FAKE_WINDOW; `rename-window` records its last argument.
mkdir -p "$TMP_DIR/bin"
cat > "$TMP_DIR/bin/tmux" <<'F'
#!/bin/bash
case "$1" in
  display-message)
    case "$*" in
      *window_index*) printf '%s\n' "${FAKE_TARGET:-0:work (@0)}" ;;
      *) printf '%s\n' "$FAKE_WINDOW" ;;
    esac ;;
  rename-window) printf '%s' "${@: -1}" > "$CAPTURE" ;;
esac
F
chmod +x "$TMP_DIR/bin/tmux"

failures=0
check() { # description, condition result
    if [ "$2" = "ok" ]; then printf 'PASS: %s\n' "$1"; else printf 'FAIL: %s\n' "$1"; failures=$((failures + 1)); fi
}

run_hook() { # window name, payload (empty for none), args...
    local window=$1 payload=$2
    shift 2
    rm -f "$TMP_DIR/out"
    printf '%s' "$payload" | TMUX=/tmp/fake,1,0 TMUX_PANE=%1 FAKE_WINDOW="$window" CAPTURE="$TMP_DIR/out" \
        PATH="$TMP_DIR/bin:$PATH" bash "$SCRIPT" "$@"
}
expect_title() { # description, expected window name
    local actual=
    [ -f "$TMP_DIR/out" ] && actual=$(cat "$TMP_DIR/out")
    check "$1" "$([ "$actual" = "$2" ] && echo ok)"
}
expect_untouched() { # description
    check "$1" "$([ ! -e "$TMP_DIR/out" ] && echo ok)"
}

# Explicit emoji keeps working, including replacing every status prefix.
run_hook 'work' '' 🔵
expect_title 'explicit emoji prefixes the window name' '🔵 work'
for prefix in ✅ 🔵 🔴 🔔 💬 ⏳; do
    run_hook "$prefix work" '' ✅
    expect_title "explicit emoji replaces the $prefix prefix" '✅ work'
done
run_hook '🔴 ✅ work' '' 🔵
expect_title 'stacked prefixes are all removed' '🔵 work'

# Notification: only the elicitation types ask a question; every other type is a plain notification.
for type in permission_prompt agent_completed auth_success; do
    run_hook '✅ work' "{\"hook_event_name\":\"Notification\",\"notification_type\":\"$type\"}" auto
    expect_title "Notification $type shows the approval bell" '🔔 work'
done
for type in elicitation_dialog elicitation_url_dialog agent_needs_input; do
    run_hook '✅ work' "{\"hook_event_name\":\"Notification\",\"notification_type\":\"$type\"}" auto
    expect_title "Notification $type shows the answer bubble" '💬 work'
done

# Stop: the workflow-status line chooses the icon; no status line keeps the plain done mark.
stop_event() { # last_assistant_message, optional background_tasks JSON
    jq -nc --arg msg "$1" --argjson tasks "${2:-null}" \
        '{hook_event_name:"Stop", last_assistant_message:$msg} + (if $tasks == null then {} else {background_tasks:$tasks} end)'
}
run_hook '🔵 work' "$(stop_event $'Plan below.\n\n[workflow-status:approval] Review the plan.')" auto
expect_title 'Stop approval shows the bell' '🔔 work'
run_hook '🔵 work' "$(stop_event $'[workflow-status:answer] Which branch?\n')" auto
expect_title 'Stop answer shows the bubble' '💬 work'
run_hook '🔵 work' "$(stop_event '[workflow-status:subagent] Reviewer is checking.')" auto
expect_title 'Stop subagent shows the hourglass' '⏳ work'
run_hook '🔵 work' "$(stop_event '[workflow-status:complete] Merged.')" auto
expect_title 'Stop complete shows the check mark' '✅ work'
run_hook '🔵 work' "$(stop_event 'Just an answer.')" auto
expect_title 'Stop without a status line keeps the check mark' '✅ work'
run_hook '🔵 work' '{"hook_event_name":"Stop"}' auto
expect_title 'Stop without a message keeps the check mark' '✅ work'
run_hook '🔵 work' "$(stop_event $'[workflow-status:complete] Done.\r\n')" auto
expect_title 'CRLF line endings still parse the status line' '✅ work'
run_hook '🔵 work' "$(stop_event '[workflow-status:approval]')" auto
expect_title 'a status line without a summary is ignored' '✅ work'

pending='[{"type":"subagent","status":"running"}]'
run_hook '🔵 work' "$(stop_event '[workflow-status:complete] Done.' "$pending")" auto
expect_title 'a running subagent turns complete into the hourglass' '⏳ work'
run_hook '🔵 work' "$(stop_event 'Waiting.' "$pending")" auto
expect_title 'a running subagent without a status line shows the hourglass' '⏳ work'
run_hook '🔵 work' "$(stop_event '[workflow-status:approval] Review.' "$pending")" auto
expect_title 'a running subagent does not override an approval request' '🔔 work'
run_hook '🔵 work' "$(stop_event '[workflow-status:complete] Done.' '[{"type":"subagent","status":"completed"}]')" auto
expect_title 'a finished subagent does not change the check mark' '✅ work'

# The shared workflow-status helper is found through absolute and relative install symlinks (as install.sh links the hooks).
mkdir -p "$TMP_DIR/abs/hooks" "$TMP_DIR/rel/hooks"
ln -s "$SCRIPT" "$TMP_DIR/abs/hooks/tmux-agent-status.sh"
ln -s "$(realpath --relative-to="$TMP_DIR/rel/hooks" "$SCRIPT")" "$TMP_DIR/rel/hooks/tmux-agent-status.sh"
for kind in abs rel; do
    SYMLINK_SCRIPT="$TMP_DIR/$kind/hooks/tmux-agent-status.sh"
    rm -f "$TMP_DIR/out"
    printf '%s' "$(stop_event '[workflow-status:answer] Which branch?')" | TMUX=/tmp/fake,1,0 TMUX_PANE=%1 FAKE_WINDOW='🔵 work' \
        CAPTURE="$TMP_DIR/out" PATH="$TMP_DIR/bin:$PATH" bash "$SYMLINK_SCRIPT" auto
    expect_title "auto resolves the helper through a $kind symlink" '💬 work'
done

# Events and payloads without a mapped icon leave the window alone.
run_hook '🔵 work' '{"hook_event_name":"PostToolUse"}' auto
expect_untouched 'unmapped events do not rename the window'
run_hook '🔵 work' 'not json' auto
expect_untouched 'malformed JSON does not rename the window'
run_hook '🔵 work' '' auto
expect_untouched 'empty stdin does not rename the window'

# Outside tmux the script does nothing.
rm -f "$TMP_DIR/out"
printf '%s' '{"hook_event_name":"Notification"}' | env -u TMUX FAKE_WINDOW=work CAPTURE="$TMP_DIR/out" PATH="$TMP_DIR/bin:$PATH" bash "$SCRIPT" auto
expect_untouched 'outside tmux nothing is renamed'

# TEMPORARY DIAGNOSTIC (issue #543): the opt-in debug log. Run a copy laid out like the toolkit so the
# log lands in the temp tree, never in the real repository.
DBG_ROOT="$TMP_DIR/dbg"
DBG_LOG="$DBG_ROOT/diagnostics/tmux-agent-status/debug.log"
mkdir -p "$DBG_ROOT/components/hooks" "$DBG_ROOT/diagnostics/tmux-agent-status"
cp "$SCRIPT" "$DBG_ROOT/components/hooks/tmux-agent-status.sh"
run_debug() { # env assignments are passed through "$@" before the emoji
    rm -f "$TMP_DIR/out"
    env -u TMUX_PANE TMUX=/tmp/fake,1,0 FAKE_WINDOW='🔵 work' FAKE_TARGET='4:work (@4)' CAPTURE="$TMP_DIR/out" \
        PATH="$TMP_DIR/bin:$PATH" "$@" bash "$DBG_ROOT/components/hooks/tmux-agent-status.sh" ✅
}

run_debug TMUX_PANE=%7
expect_title 'without the debug variable the rename still happens' '✅ work'
check 'without the debug variable no log is written' "$([ ! -e "$DBG_LOG" ] && echo ok)"

run_debug TMUX_PANE=%7 TMUX_AGENT_STATUS_DEBUG=1
expect_title 'with the debug variable the rename still happens' '✅ work'
line=$(cat "$DBG_LOG" 2>/dev/null || true)
for field in 'tmux_pane=%7' 'target_pane=%7' 'target="4:work (@4)"' 'ppid=' 'parent=' 'cwd=' 'arg="✅"' 'emoji="✅"' 'ts='; do
    check "debug log records $field" "$(printf '%s' "$line" | grep -qF -- "$field" && echo ok)"
done
check 'debug log has exactly one line per call' "$([ "$(wc -l <"$DBG_LOG")" -eq 1 ] && echo ok)"

rm -f "$DBG_LOG"
run_debug TMUX_AGENT_STATUS_DEBUG=1
line=$(cat "$DBG_LOG" 2>/dev/null || true)
check 'an empty TMUX_PANE is recorded as <unset>' "$(printf '%s' "$line" | grep -qF 'tmux_pane=<unset>' && echo ok)"
check 'no -t target is recorded as none' "$(printf '%s' "$line" | grep -qF 'target_pane=none' && echo ok)"

# Past about 100KB the oldest lines are dropped and the newest line is kept.
head -c 110000 /dev/zero | tr '\0' 'x' | fold -w 100 >"$DBG_LOG"
run_debug TMUX_PANE=%7 TMUX_AGENT_STATUS_DEBUG=1
check 'an oversized debug log is truncated' "$([ "$(wc -c <"$DBG_LOG")" -lt 102400 ] && echo ok)"
check 'truncation keeps the newest line' "$(tail -n 1 "$DBG_LOG" | grep -qF 'tmux_pane=%7' && echo ok)"

# Best effort: a missing diagnostic directory or an unwritable log never blocks or creates anything.
rm -rf "$DBG_ROOT/diagnostics"
run_debug TMUX_PANE=%7 TMUX_AGENT_STATUS_DEBUG=1
expect_title 'a missing diagnostic directory does not block the rename' '✅ work'
check 'a missing diagnostic directory is not created' "$([ ! -e "$DBG_ROOT/diagnostics" ] && echo ok)"
mkdir -p "$DBG_LOG"
run_debug TMUX_PANE=%7 TMUX_AGENT_STATUS_DEBUG=1
expect_title 'an unwritable debug log does not block the rename' '✅ work'

[ "$failures" -eq 0 ]
