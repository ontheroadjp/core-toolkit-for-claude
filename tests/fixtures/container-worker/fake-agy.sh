#!/usr/bin/env bash
# Stands in for Antigravity CLI in the Docker integration test (issue #659). It runs the prompt as a
# shell script and answers with the events of `agy --output-format stream-json`, without login or
# network access.
set -euo pipefail

# The options of a review; its directory is the last argument (issue #664).
review='--no-server --input-format stream-json --output-format stream-json --model gemini-4-neon-medium --disable-slash-commands --settings {"agentMode":"","permissions":{"deny":["write_file(*)","command(*)","mcp(*)","execute_url(*)"]}} --add-dir'
conversation_id=$(cat /proc/sys/kernel/random/uuid)
options=()
while [ $# -gt 0 ]; do
  case "$1" in
    --resume) conversation_id=$2; shift 2 ;;
    *) options+=("$1"); shift ;;
  esac
done
expected='--no-server --input-format stream-json --output-format stream-json --dangerously-skip-permissions'
[ "${options[*]}" = "$expected" ] || [ "${options[*]}" = "$review ${options[*]: -1}" ] || { echo "unexpected options: ${options[*]}" >&2; exit 2; }
prompt=$(jq -er 'select(.event == "user") | .message.content')
RESUME_NOTICE=${prompt%%$'\n'*}
export RESUME_NOTICE

jq -nc --arg id "$conversation_id" '{event: "init", conversation_id: $id, init: {}}'
finish() {
  jq -nc --arg id "$conversation_id" --arg status "$1" --arg response "$2" --arg error "$3" \
    '{event: "result", result: {conversation_id: $id, status: $status, response: $response, error: $error}}'
}
if result="$(bash -s <<<"$prompt" 2>&1)"; then
  finish SUCCESS "$result" ''
else
  finish ERROR '' "$result"
  exit 1
fi
