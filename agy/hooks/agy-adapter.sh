#!/usr/bin/env bash
# Antigravity CLI/App <-> core-toolkit-for-claude hook adapter.
# Translates Antigravity camelCase hook payloads/outputs to/from
# Claude Code-compatible hook scripts without modifying the toolkit repo.
set -euo pipefail

MODE="${1:-}"

[[ -n "$MODE" ]] || exit 0
guard_error() {
    printf '%s\n' '{"decision":"deny","reason":"The toolkit destructive-command guard could not evaluate the command."}'
}

if ! command -v jq >/dev/null 2>&1; then
    if [[ "$MODE" == guard-destructive ]]; then guard_error; fi
    exit 0
fi

adapter_dir="${BASH_SOURCE[0]%/*}"
[[ "$adapter_dir" != "${BASH_SOURCE[0]}" ]] || adapter_dir='.'
TOOLKIT_HOOKS="${TOOLKIT_HOOKS:-$adapter_dir/../../components/hooks}"

if ! raw_payload="$(cat)"; then
    if [[ "$MODE" == guard-destructive ]]; then guard_error; fi
    exit 0
fi
[[ -n "$raw_payload" ]] || raw_payload='{}'

# Extract the last assistant message text from Antigravity's transcript.jsonl.
extract_last_assistant_message() {
    local transcript_path
    transcript_path="$(printf '%s' "$raw_payload" | jq -r '.transcriptPath // ""' 2>/dev/null || true)"
    if [[ -z "$transcript_path" || ! -r "$transcript_path" ]]; then
        printf ''
        return 0
    fi
    jq -rs '
        [ .[] | select(.type == "PLANNER_RESPONSE" and (.content | type == "string") and (.content | length > 0)) | .content ]
        | last // ""
    ' "$transcript_path" 2>/dev/null || printf ''
}

# Antigravity PreToolUse -> Claude Code PreToolUse payload
build_pre_tool_payload() {
    printf '%s' "$raw_payload" | jq -c '
        (.toolCall.name // "") as $name
        | (.toolCall.args // {}) as $args
        | (if $name == "run_command" then
             { tool_name: "Bash", tool_input: { command: ($args.CommandLine // "") } }
           elif $name == "read_file" then
             { tool_name: "Read", tool_input: { file_path: ($args.Path // "") } }
           elif $name == "write_file" then
             { tool_name: "Write", tool_input: { file_path: ($args.Path // ""), content: ($args.Content // "") } }
           elif $name == "edit_file" then
             { tool_name: "Edit", tool_input: { file_path: ($args.Path // "") } }
           elif $name == "update_steps" then
             { tool_name: "update_plan", tool_input: $args }
           else
             { tool_name: $name, tool_input: $args }
           end)
        + {
            hook_event_name: "PreToolUse",
            session_id: (.conversationId // ""),
            transcript_path: (.transcriptPath // ""),
            cwd: (.cwd // "")
          }
    ' 2>/dev/null
}

# Antigravity Stop -> Claude Code Stop payload
build_stop_payload() {
    local last_msg
    last_msg="$(extract_last_assistant_message)"
    printf '%s' "$raw_payload" | jq -c --arg last_msg "$last_msg" '
        {
            hook_event_name: "Stop",
            session_id: (.conversationId // ""),
            transcript_path: (.transcriptPath // ""),
            cwd: (.cwd // ""),
            last_assistant_message: $last_msg
        }
    ' 2>/dev/null
}

case "$MODE" in
    guard-destructive)
        if ! cc_payload="$(build_pre_tool_payload)" ||
            ! jq -e '.tool_name == "Bash" and (.tool_input.command | type == "string" and length > 0)' \
                <<< "$cc_payload" >/dev/null ||
            ! out="$(bash "$TOOLKIT_HOOKS/guard-destructive-cmd.sh" <<< "$cc_payload")"; then
            guard_error
        elif [[ -z "$out" ]]; then
            printf '%s\n' '{}'
        elif jq -e '.hookSpecificOutput.permissionDecision == "ask"' <<< "$out" >/dev/null; then
            printf '%s\n' '{"decision":"ask"}'
        elif ! jq -ces 'select(length == 1 and .[0].decision == "block") |
            {decision: "deny", reason: .[0].reason}' <<< "$out"; then
            guard_error
        fi
        ;;

    auto-approve)
        cc_payload="$(build_pre_tool_payload)" || exit 0
        out="$(bash "$TOOLKIT_HOOKS/auto-approve-readonly.sh" <<< "$cc_payload" 2>/dev/null)" || exit 0
        if [[ -z "$out" ]]; then
            # Fallback to normal Antigravity confirmation prompt (respects Always Allow cache).
            printf '%s\n' '{"decision": "ask"}'
            exit 0
        fi
        decision="$(printf '%s' "$out" | jq -r '.decision // ""' 2>/dev/null || true)"
        case "$decision" in
            approve)
                printf '%s\n' '{"decision": "auto_approve"}'
                ;;
            block)
                reason="$(printf '%s' "$out" | jq -r '.reason // "Blocked by safety policy"' 2>/dev/null || printf 'Blocked by safety policy')"
                jq -cn --arg reason "$reason" '{"decision": "deny", "reason": $reason}'
                ;;
            *)
                printf '%s\n' '{"decision": "ask"}'
                ;;
        esac
        ;;

    tmux-working)
        bash "$TOOLKIT_HOOKS/tmux-agent-status.sh" "🔵" </dev/null >/dev/null 2>&1 || true
        printf '%s\n' '{}'
        ;;

    tmux-stop)
        cc_payload="$(build_stop_payload)" || exit 0
        bash "$TOOLKIT_HOOKS/tmux-agent-status.sh" auto <<< "$cc_payload" >/dev/null 2>&1 || true
        ;;

    cleanup-session)
        cc_payload="$(build_stop_payload)" || exit 0
        bash "$TOOLKIT_HOOKS/cleanup-session.sh" <<< "$cc_payload" >/dev/null 2>&1 || true
        ;;

    notify-slack)
        cc_payload="$(build_stop_payload)" || exit 0
        bash "$TOOLKIT_HOOKS/notify-slack.sh" <<< "$cc_payload" >/dev/null 2>&1 || true
        ;;

    *)
        exit 0
        ;;
esac

exit 0
