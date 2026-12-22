#!/bin/bash
# Shared workflow-status helper for hooks/cleanup-session.sh and hooks/tmux-agent-status.sh.
# Sourced by the hooks; it sets no shell options so the caller keeps control of them.
#
# The state names mirror the `[workflow-status:<state>] <summary>` line that /work and
# /review-merge parents write as the last line of a response. Although AI-generated and
# spoofable, this is safe because its sole effects are deleting session state (fail-closed)
# and updating the tmux icon — never granting permissions (issue #539). notify-slack.sh keeps
# its own (stricter) parser because it also builds the Slack text; if the state vocabulary
# changes, update both.

# workflow_stop_state [payload]
#   $1 is the raw Stop hook payload JSON. Prints exactly one of:
#     approval | answer | subagent | complete | none
#   - The state comes from the last non-empty line of last_assistant_message
#     (CR removed); the summary after the state must not be empty.
#   - A running or pending subagent in background_tasks turns complete (or no status
#     line) into subagent; approval and answer are never overridden.
#   - Without jq, or for an unparsable payload, it prints none.
workflow_stop_state() {
    local payload="${1:-}" state
    state=$(printf '%s' "$payload" | jq -r '
        def status_state:
            ((.last_assistant_message | strings // "") | gsub("\r"; "") | split("\n")
             | map(select(test("\\S"))) | last // "") as $line
            | ([$line | capture("^\\[workflow-status:(?<state>approval|answer|subagent|complete)\\] (?<summary>[^\\r\\n]+)$")][0].state);
        def child_pending:
            any(.background_tasks | arrays | .[];
                objects | .type == "subagent" and (.status == "running" or .status == "pending"));
        status_state as $state
        | if child_pending and ($state == null or $state == "complete") then "subagent"
          else ($state // "none") end
    ' 2>/dev/null) || state=
    printf '%s\n' "${state:-none}"
}
