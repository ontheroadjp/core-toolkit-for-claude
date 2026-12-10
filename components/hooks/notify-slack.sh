#!/bin/bash
set -euo pipefail

token_file="${XDG_CONFIG_HOME:-$HOME/.config}/notify-server/token"
# Notifications are optional. Skip them if the local relay is not configured.
[[ -f "$token_file" && -r "$token_file" ]] || exit 0
# A successful read with this delimiter means the file contained a NUL.
token=
if IFS= read -r -d '' token 2>/dev/null < "$token_file" ||
   [[ ! "${token%$'\n'}" =~ ^[0123456789abcdef]{64}$ ]]; then
  exit 0
fi
token=${token%$'\n'}

port=${NOTIFY_PORT:-8787}
[[ "$port" =~ ^[0-9]{1,5}$ ]] && (( 10#$port > 0 && 10#$port <= 65535 )) || exit 0

# Invalid input should not interfere with the agent session.
payload=$(jq -ces '
  select(length == 1) | .[0] | objects
  | select(
      (.hook_event_name | strings | length > 0)
      and all(.message, .cwd, .session_id; . == null or type == "string")
    )
' 2>/dev/null) || exit 0

case "$0" in
  .codex/hooks/*|*/.codex/hooks/*) service="Codex" ;;
  *) service="Claude Code" ;;
esac

event=$(printf '%s' "$payload" | jq -r '.hook_event_name')
cwd=$(printf '%s'   "$payload" | jq -r '.cwd // ""')
session=$(printf '%s' "$payload" | jq -r '.session_id // "unknown"')
message=$(printf '%s' "$payload" | jq -r '.message // ""')

project=$(printf '%s' "$cwd" | awk -F/ '{ for (i=NF; i>0; i--) if ($i != "") { print $i; exit } }')
[ -z "$project" ] && project="unknown"

# repo is optional; omit it when unusable so the server does not reject the request (400).
repo=$project
if [[ "$repo" == "unknown" || -z "${repo//[[:space:]]/}" || ${#repo} -gt 200 ]]; then
  repo=
fi

branch=$(git -C "$cwd" rev-parse --abbrev-ref HEAD 2>/dev/null || printf '%s' "unknown")
session_short=$(printf '%s' "$session" | cut -c1-8)

case "$event" in
  Notification)
    title="🔔 Permission/input needed"
    body="${message:-Waiting for user input}"
    ;;
  Stop)
    title="✅ Response finished"
    body="Waiting for next instruction"
    ;;
  *)
    title="ℹ️ $event"
    body="${message:-(no message)}"
    ;;
esac

text=$(printf '%s\n%s\n%s @ %s (session %s)' \
  "$title" "$body" "$project" "$branch" "$session_short")

json=$(jq -nc --arg service "$service" --arg text "$text" --arg repo "$repo" \
  '{service: $service, text: $text} + (if $repo != "" then {repo: $repo} else {} end)')

# Pass the credential through a file descriptor to keep it out of curl's arguments.
# A relay outage must not block the agent session beyond the request timeout.
curl --disable --noproxy '*' --silent --max-time 10 --fail -X POST \
  -H 'Content-Type: application/json' \
  -H @/dev/fd/3 \
  --data "$json" \
  "http://127.0.0.1:$((10#$port))/notify" \
  3<<<"Authorization: Bearer $token" >/dev/null 2>&1 || true

exit 0
