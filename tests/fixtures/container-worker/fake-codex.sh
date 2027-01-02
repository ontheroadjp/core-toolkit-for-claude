#!/usr/bin/env bash
# Stands in for Codex CLI in the Docker integration test (issue #657). It runs the prompt as a shell
# script and answers with the events of `codex exec --json`, without login or network access.
set -euo pipefail

[ "${1:-}" = exec ] || { echo "unexpected command: $*" >&2; exit 2; }
if [ "${2:-}" = resume ]; then
  # codex exec resume <options> <thread id> -
  thread_id=${*: -2:1}
  IFS= read -r RESUME_NOTICE
  export RESUME_NOTICE
else
  thread_id=$(cat /proc/sys/kernel/random/uuid)
fi
[ "${*: -1}" = - ] || { echo 'the prompt must come from stdin' >&2; exit 2; }

jq -nc --arg id "$thread_id" '{type: "thread.started", thread_id: $id}, {type: "turn.started"}'
if result="$(bash -s 2>&1)"; then
  jq -nc --arg text "$result" \
    '{type: "item.completed", item: {id: "item_0", type: "agent_message", text: $text}}, {type: "turn.completed", usage: {}}'
else
  jq -nc --arg message "$result" '{type: "turn.failed", error: {message: $message}}'
  exit 1
fi
