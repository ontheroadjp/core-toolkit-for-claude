#!/usr/bin/env bash
set -euo pipefail
unset TMUX_PANE TMUX_DASHBOARD_BASE_URL CLAUDE_CODE_KIT_CONTAINER_WORKER NOTIFY_PORT

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="${REPO_DIR}/components/hooks/notify-slack.sh"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

mkdir -p "$TMP_DIR/bin" "$TMP_DIR/cfg/notify-server" "$TMP_DIR/.codex/hooks"
ln -s "$SCRIPT" "$TMP_DIR/.codex/hooks/notify-slack.sh"
ln -s "$REPO_DIR/components/hooks/auto-approve-readonly.sh" "$TMP_DIR/.codex/hooks/auto-approve-readonly.sh"
printf '%s\n' "$(printf 'a%.0s' {1..64})" > "$TMP_DIR/cfg/notify-server/token"
# Count every invocation, even if a request lacks --data.
cat > "$TMP_DIR/bin/curl" <<'F'
#!/bin/bash
printf 'request\n' >> "$CAPTURE.calls"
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
    : > "$TMP_DIR/out.calls"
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

git init -q "$TMP_DIR/main project"
git -C "$TMP_DIR/main project" -c user.name=Test -c user.email=test \
    commit -q --allow-empty -m initial
git -C "$TMP_DIR/main project" worktree add -q -b linked "$TMP_DIR/linked checkout"
mkdir -p "$TMP_DIR/main project/nested" "$TMP_DIR/linked checkout/nested" "$TMP_DIR/outside"

run "$TMP_DIR/main project/nested" >/dev/null
expect_text 'repository subdirectory uses the checkout name in both fields' \
    '.repo == "main project" and (.text | contains("\nmain project @ "))'

run "$TMP_DIR/linked checkout/nested" >/dev/null
expect_text 'linked worktree uses the main checkout name and its own branch' \
    '.repo == "main project" and (.text | contains("\nmain project @ linked "))'

run "$TMP_DIR/outside" >/dev/null
expect_text 'directory outside Git uses its own name in both fields' \
    '.repo == "outside" and (.text | contains("\noutside @ unknown "))'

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
send_event '{"hook_event_name":"Stop","last_assistant_message":"All work is complete.\n[workflow-status:complete] Merged PR #42.","background_tasks":[{"type":"subagent","status":"running"}]}'
expect_text 'running child takes precedence over claimed completion' '.text | startswith("⏳ Waiting for subagents\nThe parent will continue when the delegated work returns.\n")'
send_event '{"hook_event_name":"Stop","last_assistant_message":"[workflow-status:complete] Merged PR #42.","background_tasks":[{"type":"subagent","status":"completed"}]}'
expect_text 'explicit completion still works after the child exits' '.text | startswith("✅ Work complete\nMerged PR #42.\n")'
send_event '{"hook_event_name":"Stop","background_tasks":[{"type":"shell","status":"running"},{"type":"subagent","status":"completed"}]}'
expect_text 'ended child and running shell are not a child wait' '.text | startswith("ℹ️ Response ended\n")'
send_event '{"hook_event_name":"Stop","last_assistant_message":67,"background_tasks":"legacy"}'
expect_text 'malformed optional fields fall back to ended response' '.text | startswith("ℹ️ Response ended\n")'
send_event '{"hook_event_name":"Stop","last_assistant_message":"Plan presented.\n\n[workflow-status:approval] Review #42 to continue.\n"}'
expect_text 'explicit approval carries its context' '.text | startswith("🔔 Approval needed\nReview #42 to continue.\n")'
TMUX_PANE=%42 TMUX_DASHBOARD_BASE_URL=https://localhost/tmux%20dashboard/ send_event \
    '{"hook_event_name":"Notification","notification_type":"permission_prompt"}'
expect_text 'approval appends a plain URL on the final line and preserves the relay fields' \
    '((keys | sort) == ["service", "text"]) and (.text | startswith("🔔 Approval needed\n")) and (.text | endswith("\nhttps://localhost/tmux%20dashboard/pane/%2542"))'

mkdir -p "$TMP_DIR/no-node"
printf '#!/bin/bash\nexit 127\n' > "$TMP_DIR/no-node/node"
chmod +x "$TMP_DIR/no-node/node"
TMUX_PANE=%7 TMUX_DASHBOARD_BASE_URL=http://localhost:3000 PATH="$TMP_DIR/no-node:$PATH" \
    send_event '{"hook_event_name":"Stop","last_assistant_message":"[workflow-status:complete] Finished."}' "$TMP_DIR/.codex/hooks/notify-slack.sh"
expect_text 'Codex appends the completion URL without requiring Node.js' \
    '.service == "Codex" and (.text | startswith("✅ Work complete\n")) and (.text | endswith("\nhttp://localhost:3000/pane/%257"))'

TMUX_PANE=%42 send_event '{"hook_event_name":"Stop"}'
expect_text 'a pane without a configured dashboard leaves the notification intact' \
    '.text | startswith("ℹ️ Response ended\n") and (split("\n") | length == 3)'
TMUX_DASHBOARD_BASE_URL=https://localhost send_event '{"hook_event_name":"Stop"}'
expect_text 'the dashboard URL without a pane leaves the notification intact' \
    '.text | startswith("ℹ️ Response ended\n") and (split("\n") | length == 3)'
TMUX_PANE='%42/wrong' TMUX_DASHBOARD_BASE_URL=https://localhost send_event '{"hook_event_name":"Stop"}'
expect_text 'an invalid pane leaves the notification intact' \
    '.text | startswith("ℹ️ Response ended\n") and (split("\n") | length == 3)'
TMUX_PANE=%42 TMUX_DASHBOARD_BASE_URL=$'https://localhost\nunexpected' send_event '{"hook_event_name":"Stop"}'
expect_text 'a multiline setting leaves the notification intact' \
    '.text | startswith("ℹ️ Response ended\n") and (split("\n") | length == 3)'
send_event '{"hook_event_name":"Stop","last_assistant_message":"[workflow-status:answer] Pick the branch."}'
expect_text 'explicit answer wait carries its context' '.text | startswith("💬 Answer needed\nPick the branch.\n")'
send_event '{"hook_event_name":"Stop","last_assistant_message":"[workflow-status:subagent] Reviewing #42."}' "$TMP_DIR/.codex/hooks/notify-slack.sh"
expect_text 'explicit child wait works on Codex' '.service == "Codex" and (.text | startswith("⏳ Waiting for subagents\nReviewing #42.\n"))'
send_event '{"hook_event_name":"Stop","last_assistant_message":"Tests passed.\n[workflow-status:complete] Merged PR #42."}' "$TMP_DIR/.codex/hooks/notify-slack.sh"
expect_text 'explicit completion works on Codex' '.service == "Codex" and (.text | startswith("✅ Work complete\nMerged PR #42.\n")) and ((keys | sort) == ["service", "text"])'
# shellcheck disable=SC2016 # The JSON fixture contains literal Markdown fences.
send_event '{"hook_event_name":"Stop","last_assistant_message":"```text\n[workflow-status:complete] Example.\n```"}'
expect_text 'a status in a code fence cannot declare completion' '.text | startswith("ℹ️ Response ended\nCheck the session for details.\n")'
send_event '{"hook_event_name":"Stop","last_assistant_message":"<PrE class=\"examples > output\">\nA literal example.\n[workflow-status:complete] Example."}'
expect_text 'an unclosed HTML pre block with attributes cannot declare completion or supply an excerpt' '.text | startswith("ℹ️ Response ended\nCheck the session for details.\n")'
send_event '{"hook_event_name":"Stop","last_assistant_message":"<pre class=\"\nexample\">\n[workflow-status:complete] Example."}'
expect_text 'an HTML pre block with multiline attributes cannot declare completion' '.text | startswith("ℹ️ Response ended\nCheck the session for details.\n")'
send_event '{"hook_event_name":"Stop","last_assistant_message":"<pre>\n[workflow-status:complete] Example.\n</PRE >"}'
expect_text 'a closed HTML pre block cannot supply an excerpt' '.text | startswith("ℹ️ Response ended\nCheck the session for details.\n")'
send_event '{"hook_event_name":"Stop","last_assistant_message":"<pre>\n[workflow-status:complete] Example.\n</pre>\n[workflow-status:complete] Merged PR #42."}'
expect_text 'a real status after a closed HTML pre block is recognized' '.text | startswith("✅ Work complete\nMerged PR #42.\n")'
send_event '{"hook_event_name":"Stop","last_assistant_message":"> [workflow-status:complete] Example.\n[workflow-status:complete] Example.\nFollow-up needed."}'
expect_text 'quoted or non-final status cannot declare completion' '.text | startswith("ℹ️ Response ended\nFollow-up needed.\n")'
# shellcheck disable=SC2016 # The JSON fixture contains literal Markdown fences.
send_event '{"hook_event_name":"Stop","last_assistant_message":"````text\n```\ninternal-code\n````\npassword=example\n日本語 <@U123> & <!channel>\u0000done"}'
expect_text 'excerpt skips code and credential-like lines and escapes Slack markup' '.text | startswith("ℹ️ Response ended\n日本語 &lt;@U123&gt; &amp; &lt;!channel&gt; done\n")'
send_event "$(jq -nc '{hook_event_name:"Stop",last_assistant_message:("日" * 190)}')"
expect_text 'excerpt bounds the number of Unicode characters' '.text | split("\n")[1] | length == 180 and endswith("…")'
fixture_domain=example.invalid
fixture_email="test.user@$fixture_domain"
send_event "$(jq -nc --arg email "$fixture_email" '{hook_event_name:"Stop",last_assistant_message:("Reply to " + $email + ".\nThe branch validation passed.")}')"
expect_text 'bare email is omitted and the next safe line is used' '.text | startswith("ℹ️ Response ended\nThe branch validation passed.\n")'
fixture_login=sample-user
send_event "$(jq -nc --arg login "$fixture_login" '{hook_event_name:"Stop",last_assistant_message:("Updated /home/" + $login + "/project.\nAlso updated ~/work/project.")}')"
expect_text 'Linux and tilde home paths fall back to generic text' '.text | startswith("ℹ️ Response ended\nCheck the session for details.\n")'
send_event '{"hook_event_name":"Notification","notification_type":"permission_prompt","message":"Run from C:\\Users\\sample-user\\project."}'
expect_text 'Windows home paths are omitted from notifications' '.text | startswith("🔔 Approval needed\nCheck the session for details.\n")'
send_event "$(jq -nc --arg login "$fixture_login" '{hook_event_name:"Stop",last_assistant_message:("Updated /Users/" + $login + "/project.")}')"
expect_text 'macOS home paths fall back to generic text' '.text | startswith("ℹ️ Response ended\nCheck the session for details.\n")'
HOME=/custom/location/sample-user send_event '{"hook_event_name":"Stop","last_assistant_message":"Updated /custom/location/sample-user/project."}'
expect_text 'the configured home directory also falls back to generic text' '.text | startswith("ℹ️ Response ended\nCheck the session for details.\n")'
fake_pat="ghp_$(printf 'x%.0s' {1..36})"
send_event "$(jq -nc --arg value "$fake_pat" '{hook_event_name:"Stop",last_assistant_message:("Please check " + $value)}')"
expect_text 'bare credential format falls back to generic text' '.text | startswith("ℹ️ Response ended\nCheck the session for details.\n")'
send_event "$(jq -nc --arg email "$fixture_email" '{hook_event_name:"Stop",last_assistant_message:("[workflow-status:approval] Send the plan to " + $email + ".")}')"
expect_text 'explicit summaries use the same filter and state-specific fallback' '.text | startswith("🔔 Approval needed\nReview the workflow plan to continue.\n")'
send_event '{"hook_event_name":"Stop","last_assistant_message":"[workflow-status:approval] API\t key = mock-value"}'
expect_text 'explicit summaries normalize whitespace before checking for credentials' '.text | startswith("🔔 Approval needed\nReview the workflow plan to continue.\n")'
send_event '{"hook_event_name":"Stop","last_assistant_message":"API\t key = mock-value\nCheck the branch."}'
expect_text 'ordinary excerpts also normalize whitespace before checking for credentials' '.text | startswith("ℹ️ Response ended\nCheck the branch.\n")'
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

check_delivery() { # expected requests per event
    local expected="$1" event output marker="${CLAUDE_CODE_KIT_CONTAINER_WORKER:-unset}"
    for event in Stop Notification PermissionRequest; do
        if [[ "$event" == PermissionRequest ]]; then
            output=$(send_event '{"hook_event_name":"PermissionRequest","tool_name":"MCPWrite","tool_input":{}}' \
                "$TMP_DIR/.codex/hooks/auto-approve-readonly.sh")
            check "worker=$marker Codex fallback stays neutral" "$([ "$output" = '{}' ] && echo ok)"
        else
            send_event "{\"hook_event_name\":\"$event\"}"
        fi
        check "worker=$marker $event request count is $expected" \
            "$([ "$(wc -l < "$TMP_DIR/out.calls")" -eq "$expected" ] && echo ok)"
    done
}

check_delivery 1
CLAUDE_CODE_KIT_CONTAINER_WORKER=0 check_delivery 1
CLAUDE_CODE_KIT_CONTAINER_WORKER=1 check_delivery 0

[ "$failures" -eq 0 ]
