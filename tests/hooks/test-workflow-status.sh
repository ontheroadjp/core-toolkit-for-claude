#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=components/hooks/lib/workflow-status.sh
. "${REPO_DIR}/components/hooks/lib/workflow-status.sh"

failures=0
check() { # description, condition result
    if [ "$2" = "ok" ]; then printf 'PASS: %s\n' "$1"; else printf 'FAIL: %s\n' "$1"; failures=$((failures + 1)); fi
}
expect_state() { # description, expected state, payload
    local actual
    actual=$(workflow_stop_state "$3")
    check "$1" "$([ "$actual" = "$2" ] && echo ok)"
}
stop_event() { # last_assistant_message, optional background_tasks JSON
    jq -nc --arg msg "$1" --argjson tasks "${2:-null}" \
        '{hook_event_name:"Stop", last_assistant_message:$msg} + (if $tasks == null then {} else {background_tasks:$tasks} end)'
}

# Each workflow-status state is read from the last non-empty line.
expect_state 'approval' approval "$(stop_event $'Plan below.\n\n[workflow-status:approval] Review the plan.')"
expect_state 'answer' answer "$(stop_event $'[workflow-status:answer] Which branch?\n')"
expect_state 'subagent' subagent "$(stop_event '[workflow-status:subagent] Reviewer is checking.')"
expect_state 'complete' complete "$(stop_event $'Merged.\n\n[workflow-status:complete] PR merged.\n\n')"
expect_state 'CRLF line endings' complete "$(stop_event $'[workflow-status:complete] Done.\r\n')"

# Anything that is not a well-formed last-line status is none.
expect_state 'plain response' none "$(stop_event 'Just an answer.')"
expect_state 'empty message' none "$(stop_event '')"
expect_state 'missing message' none '{"hook_event_name":"Stop"}'
expect_state 'null message' none '{"hook_event_name":"Stop","last_assistant_message":null}'
expect_state 'status line without a summary' none "$(stop_event '[workflow-status:complete]')"
expect_state 'status line with a blank summary' none "$(stop_event '[workflow-status:complete] ')"
expect_state 'unknown state name' none "$(stop_event '[workflow-status:done] Finished.')"
expect_state 'status line that is not the last line' none "$(stop_event $'[workflow-status:complete] Done.\nAnd one more thing.')"
expect_state 'status text in the middle of a line' none "$(stop_event 'See [workflow-status:complete] Done.')"
expect_state 'malformed JSON' none 'not json'
expect_state 'empty payload' none ''
expect_state 'non-string message' none '{"hook_event_name":"Stop","last_assistant_message":42}'

# Running or pending subagents turn complete / no status into subagent; other states stay.
running='[{"type":"subagent","status":"running"}]'
pending='[{"type":"subagent","status":"pending"}]'
expect_state 'running subagent with complete' subagent "$(stop_event '[workflow-status:complete] Done.' "$running")"
expect_state 'pending subagent with complete' subagent "$(stop_event '[workflow-status:complete] Done.' "$pending")"
expect_state 'running subagent without a status line' subagent "$(stop_event 'Waiting.' "$running")"
expect_state 'running subagent keeps approval' approval "$(stop_event '[workflow-status:approval] Review.' "$running")"
expect_state 'running subagent keeps answer' answer "$(stop_event '[workflow-status:answer] Which?' "$running")"
expect_state 'finished subagent leaves complete' complete "$(stop_event '[workflow-status:complete] Done.' '[{"type":"subagent","status":"completed"}]')"
expect_state 'non-subagent task leaves complete' complete "$(stop_event '[workflow-status:complete] Done.' '[{"type":"shell","status":"running"}]')"

# Without jq the helper degrades to none instead of failing the hook.
NOJQ_BIN=$(mktemp -d)
trap 'rm -rf "$NOJQ_BIN"' EXIT
for tool in bash cat printf; do
    tool_path=$(command -v "$tool" || true)
    if [ -n "$tool_path" ]; then ln -s "$tool_path" "$NOJQ_BIN/$tool"; fi
done
no_jq_state=$(PATH="$NOJQ_BIN" bash -c '. "$1"; workflow_stop_state "$2"' _ "${REPO_DIR}/components/hooks/lib/workflow-status.sh" "$(stop_event '[workflow-status:complete] Done.')")
check 'without jq the state is none' "$([ "$no_jq_state" = none ] && echo ok)"

[ "$failures" -eq 0 ]
