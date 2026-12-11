#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="${REPO_DIR}/components/hooks/notify-slack.sh"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

mkdir -p "$TMP_DIR/bin" "$TMP_DIR/cfg/notify-server" "$TMP_DIR/.codex/hooks"
ln -s "$SCRIPT" "$TMP_DIR/.codex/hooks/notify-slack.sh"
ln -s "$REPO_DIR/components/hooks/auto-approve-readonly.sh" "$TMP_DIR/.codex/hooks/auto-approve-readonly.sh"
printf '%s\n' "$(printf 'a%.0s' {1..64})" > "$TMP_DIR/cfg/notify-server/token"
# Fake curl: record the --data argument.
cat > "$TMP_DIR/bin/curl" <<'F'
#!/bin/bash
while [ $# -gt 0 ]; do
  if [ "$1" = "--data" ]; then printf '%s' "$2" > "$CAPTURE"; fi
  shift
done
F
chmod +x "$TMP_DIR/bin/curl"

failures=0
check() { # description, condition result
    if [ "$2" = "ok" ]; then printf 'PASS: %s\n' "$1"; else printf 'FAIL: %s\n' "$1"; failures=$((failures + 1)); fi
}
send_event() { # payload, optional script path
    rm -f "$TMP_DIR/out"
    printf '%s' "$1" | CAPTURE="$TMP_DIR/out" XDG_CONFIG_HOME="$TMP_DIR/cfg" PATH="$TMP_DIR/bin:$PATH" \
        CLAUDE_CODE_KIT_STATE_HOME="$TMP_DIR/state" bash "${2:-$SCRIPT}"
}
run() { # cwd
    local input rc=0
    input=$(jq -nc --arg cwd "$1" '{hook_event_name:"Stop", cwd:$cwd, session_id:"abcdef123"}')
    send_event "$input" || rc=$?
    echo "$rc"
}
expect_text() { # description, jq expression
    check "$1" "$(jq -e "$2" "$TMP_DIR/out" >/dev/null && echo ok)"
}

rc=$(run "/work/my-project")
check 'exit 0 on normal run' "$([ "$rc" = 0 ] && echo ok)"
check 'repo is the directory name' "$([ "$(jq -r .repo "$TMP_DIR/out")" = my-project ] && echo ok)"

rc=$(run "")
check 'exit 0 with empty cwd' "$([ "$rc" = 0 ] && echo ok)"
check 'repo omitted with empty cwd' "$(jq -e 'has("repo")|not' "$TMP_DIR/out" >/dev/null && echo ok)"

long=$(printf 'x%.0s' {1..201})
rc=$(run "/work/$long")
check 'exit 0 with 201-char dir' "$([ "$rc" = 0 ] && echo ok)"
check 'repo omitted for 201 chars' "$(jq -e 'has("repo")|not' "$TMP_DIR/out" >/dev/null && echo ok)"

ok200=$(printf 'x%.0s' {1..200})
run "/work/$ok200" >/dev/null
check 'repo kept for 200 chars' "$(jq -e '.repo|length==200' "$TMP_DIR/out" >/dev/null && echo ok)"

run "/work/unknown" >/dev/null
check 'repo omitted for unknown dir' "$(jq -e 'has("repo")|not' "$TMP_DIR/out" >/dev/null && echo ok)"

rc=$(run "/work/   ")
check 'exit 0 with whitespace-only dir' "$([ "$rc" = 0 ] && echo ok)"
check 'repo omitted for whitespace-only dir' "$(jq -e 'has("repo")|not' "$TMP_DIR/out" >/dev/null && echo ok)"


expect_text 'legacy Stop reports ended response' '.text | startswith("ℹ️ Response ended\nCheck the session for details.")'
send_event '{"hook_event_name":"Stop","last_assistant_message":"担当者へ調査を依頼しました。\n追加のメモ"}'
expect_text 'ordinary Stop includes only the first line' '.text | startswith("ℹ️ Response ended\n担当者へ調査を依頼しました。\n")'
send_event '{"hook_event_name":"Stop","background_tasks":[{"type":"shell","status":"running"},{"type":"subagent","status":"completed"},{"type":"subagent","status":"running"}]}'
expect_text 'running Claude child is a wait' '.text | startswith("⏳ Waiting for subagents\n")'
send_event '{"hook_event_name":"Stop","background_tasks":[{"type":"shell","status":"running"},{"type":"subagent","status":"completed"}]}'
expect_text 'ended child and running shell are not a child wait' '.text | startswith("ℹ️ Response ended\n")'
send_event '{"hook_event_name":"Stop","last_assistant_message":67,"background_tasks":"legacy"}'
expect_text 'malformed optional fields fall back to ended response' '.text | startswith("ℹ️ Response ended\n")'
send_event '{"hook_event_name":"Stop","last_assistant_message":"Plan presented.\n\n[workflow-status:approval] Review #42 to continue.\n"}'
expect_text 'explicit approval carries its context' '.text | startswith("🔔 Approval needed\nReview #42 to continue.\n")'
send_event '{"hook_event_name":"Stop","last_assistant_message":"[workflow-status:answer] Pick the branch."}'
expect_text 'explicit answer wait carries its context' '.text | startswith("💬 Answer needed\nPick the branch.\n")'
send_event '{"hook_event_name":"Stop","last_assistant_message":"[workflow-status:subagent] Reviewing #42."}' "$TMP_DIR/.codex/hooks/notify-slack.sh"
expect_text 'explicit child wait works on Codex' '.service == "Codex" and (.text | startswith("⏳ Waiting for subagents\nReviewing #42.\n"))'
send_event '{"hook_event_name":"Stop","last_assistant_message":"Tests passed.\n[workflow-status:complete] Merged PR #42."}' "$TMP_DIR/.codex/hooks/notify-slack.sh"
expect_text 'explicit completion works on Codex' '.service == "Codex" and (.text | startswith("✅ Work complete\nMerged PR #42.\n")) and ((keys | sort) == ["service", "text"])'
# shellcheck disable=SC2016 # The JSON fixture contains literal Markdown fences.
send_event '{"hook_event_name":"Stop","last_assistant_message":"```text\n[workflow-status:complete] Example.\n```"}'
expect_text 'a status in a code fence cannot declare completion' '.text | startswith("ℹ️ Response ended\nCheck the session for details.\n")'
send_event '{"hook_event_name":"Stop","last_assistant_message":"> [workflow-status:complete] Example.\n[workflow-status:complete] Example.\nFollow-up needed."}'
expect_text 'quoted or non-final status cannot declare completion' '.text | startswith("ℹ️ Response ended\nFollow-up needed.\n")'
# shellcheck disable=SC2016 # The JSON fixture contains literal Markdown fences.
send_event '{"hook_event_name":"Stop","last_assistant_message":"````text\n```\ninternal-code\n````\npassword=example\n日本語 <@U123> & <!channel>\u0000done"}'
expect_text 'excerpt skips code and credential-like lines and escapes Slack markup' '.text | startswith("ℹ️ Response ended\n日本語 &lt;@U123&gt; &amp; &lt;!channel&gt; done\n")'
send_event "$(jq -nc '{hook_event_name:"Stop",last_assistant_message:("日" * 190)}')"
expect_text 'excerpt bounds the number of Unicode characters' '.text | split("\n")[1] | length == 180 and endswith("…")'
send_event '{"hook_event_name":"Notification","notification_type":"permission_prompt","message":"Approve the repository write."}'
expect_text 'Claude permission notification' '.text | startswith("🔔 Approval needed\nApprove the repository write.\n")'
send_event '{"hook_event_name":"Notification","notification_type":"elicitation_dialog","message":"Which branch?"}'
expect_text 'Claude question notification' '.text | startswith("💬 Answer needed\nWhich branch?\n")'
send_event '{"hook_event_name":"Notification","notification_type":"agent_completed","message":"The child returned."}'
expect_text 'child completion notification remains neutral' '.text | startswith("🔔 Notification\nThe child returned.\n")'
approval_output=$(send_event '{"hook_event_name":"PermissionRequest","tool_name":"MCPWrite","tool_input":{"value":"private tool input"}}' "$TMP_DIR/.codex/hooks/auto-approve-readonly.sh")
check 'Codex permission fallback preserves the neutral response' "$([ "$approval_output" = '{}' ] && echo ok)"
expect_text 'Codex permission fallback reports only the tool name' '.service == "Codex" and (.text | startswith("🔔 Approval needed\nReview the Codex tool permission request (MCPWrite) to continue.\n")) and (.text | contains("private tool input") | not)'
approval_output=$(send_event '{"hook_event_name":"PermissionRequest","tool_name":"Read","tool_input":{"file_path":"/example"}}' "$TMP_DIR/.codex/hooks/auto-approve-readonly.sh")
check 'Codex auto-approval remains allowed' "$(jq -e '.hookSpecificOutput.decision.behavior == "allow"' <<< "$approval_output" >/dev/null && echo ok)"
check 'Codex auto-approval does not notify' "$([ ! -e "$TMP_DIR/out" ] && echo ok)"
send_event 'invalid JSON'
check 'malformed JSON never contacts the relay' "$([ ! -e "$TMP_DIR/out" ] && echo ok)"

[ "$failures" -eq 0 ]
