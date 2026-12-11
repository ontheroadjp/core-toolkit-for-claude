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

cwd=$(printf '%s'   "$payload" | jq -r '.cwd // ""')
session=$(printf '%s' "$payload" | jq -r '.session_id // "unknown"')

project=$(printf '%s' "$cwd" | awk -F/ '{ for (i=NF; i>0; i--) if ($i != "") { print $i; exit } }')
[ -z "$project" ] && project="unknown"

# repo is optional; omit it when unusable so the server does not reject the request (400).
repo=$project
if [[ "$repo" == "unknown" || -z "${repo//[[:space:]]/}" || ${#repo} -gt 200 ]]; then
  repo=
fi

branch=$(git -C "$cwd" rev-parse --abbrev-ref HEAD 2>/dev/null || printf '%s' "unknown")
session_short=$(printf '%s' "$session" | cut -c1-8)

valid_ipv6_host() {
  local address=${1:1:${#1}-2} ipv4 octet left right colons
  local hextet='[[:xdigit:]]{1,4}'
  local ipv4_pattern='^((0|[1-9][0-9]{0,2})\.){3}(0|[1-9][0-9]{0,2})$'
  local -a octets
  if [[ "$address" == *.* ]]; then
    ipv4=${address##*:}
    [[ "$ipv4" =~ $ipv4_pattern ]] || return 1
    IFS=. read -r -a octets <<< "$ipv4"
    for octet in "${octets[@]}"; do
      (( octet <= 255 )) || return 1
    done
    # An embedded IPv4 address occupies the last two hextets.
    address=${address%"$ipv4"}0:0
  fi

  if [[ "$address" != *::* ]]; then
    [[ "$address" =~ ^($hextet:){7}$hextet$ ]]
    return
  fi
  left=${address%%::*}
  right=${address#*::}
  [[ "$left" =~ ^($hextet(:$hextet)*)?$ && "$right" =~ ^($hextet(:$hextet)*)?$ ]] || return 1
  colons=${left//[^:]/}${right//[^:]/}
  # Each nonempty side has one more hextet than it has colons. :: must replace at least one hextet.
  (( ${#colons} + (${#left} > 0) + (${#right} > 0) < 8 ))
}

pane_url=
dashboard_base_url=${TMUX_DASHBOARD_BASE_URL:-}
pane_id=${TMUX_PANE:-}
# Accept an HTTP(S) origin and optional path without credentials, query, or fragment.
dashboard_url_pattern='^https?://([a-zA-Z0-9]([a-zA-Z0-9.-]*[a-zA-Z0-9])?|\[[a-fA-F0-9:.]+\])(:([0-9]{1,5}))?(/([a-zA-Z0-9._~/-]|%[[:xdigit:]]{2})*)?$'
if [[ "$pane_id" =~ ^%[0-9]+$ && "$dashboard_base_url" =~ $dashboard_url_pattern ]]; then
  dashboard_host=${BASH_REMATCH[1]}
  dashboard_port=${BASH_REMATCH[4]}
  if { [[ "$dashboard_host" != \[* ]] || valid_ipv6_host "$dashboard_host"; } &&
     { [[ -z "$dashboard_port" ]] || (( 10#$dashboard_port > 0 && 10#$dashboard_port <= 65535 )); }; then
    pane_url="${dashboard_base_url%/}/pane/%25${pane_id#%}"
  fi
fi

json=$(jq -c --arg service "$service" --arg project "$project" --arg branch "$branch" \
  --arg session "$session_short" --arg repo "$repo" --arg home "${HOME:-}" \
  --arg pane_url "$pane_url" '
  def oneline:
    gsub("[[:cntrl:][:space:]]+"; " ") | sub("^ +"; "") | sub(" +$"; "");

  def slack_text:
    oneline | if length > 180 then .[:179] + "…" else . end
    | gsub("&"; "&amp;") | gsub("<"; "&lt;") | gsub(">"; "&gt;");

  def shareable_line:
    oneline
    | select(($home | length < 2) or (contains($home) | not))
    | select(test([
      "https?://|password|secret|token|credential|(?:api|private)[ _-]?key|authorization|bearer|パスワード|秘密|トークン",
      "[A-Z0-9.!#$%&*+/=?^_`{|}~-]+@[A-Z0-9-]+(?:\\.[A-Z0-9-]+)+",
      "/(?:home|Users)/[^/[:space:]]+|[A-Z]:\\\\Users\\\\[^\\\\[:space:]]+|~[A-Z0-9._-]*/",
      "(?:gh[pousr]_|github_pat_|sk-|xox[baprs]-)[A-Z0-9_-]{12,}|(?:AKIA|ASIA)[A-Z0-9]{16}",
      "eyJ[A-Z0-9_-]+\\.eyJ[A-Z0-9_-]+\\.[A-Z0-9_-]+"
    ] | join("|"); "i") | not);

  def pre_tags:
    scan("</?pre(?=[[:space:]/>]|$)(?:[^>\"\\x27]|\"[^\"]*\"|\\x27[^\\x27]*\\x27)*(?:>|$)"; "i");

  def response_lines:
    gsub("\r\n"; "\n") | split("\n")
    | reduce .[] as $line ({fence: "", pre_depth: 0, excerpt: "", status_line: ""};
        (if .fence == "" then
          [$line | pre_tags] | if length > 0 then . else [$line | scan("<pre(?=[[:space:]/>]|$)"; "i")] end
        else [] end) as $pre_tags
        | if .pre_depth == 0 and .fence == "" and ($line | test("^[ ]{0,3}(`{3,}|~{3,})")) then
          .status_line = "" | .fence = ($line | capture("^[ ]{0,3}(?<fence>`{3,}|~{3,})").fence)
        elif .pre_depth > 0 or ($pre_tags | length > 0) then
          .status_line = ""
          | .pre_depth = (reduce $pre_tags[] as $tag (.pre_depth;
              if $tag | startswith("</") then [0, . - 1] | max else . + 1 end))
        elif .fence != "" and (.fence as $fence | $line | test("^[ ]{0,3}" + $fence + $fence[0:1] + "*[[:space:]]*$")) then
          .fence = "" | .status_line = ""
        elif .fence == "" and ($line | oneline | length > 0) then
          .status_line = $line
          | if .excerpt == "" and ($line | test("^(    |\t|[ ]{0,3}>|\\[workflow-status:)") | not) then
              .excerpt = ([$line | shareable_line][0] // "")
            else . end
        else . end);

  def stop_status:
    ((.last_assistant_message | strings // "") | response_lines) as $response
    | ([ $response.status_line | capture("^\\[workflow-status:(?<state>approval|answer|subagent|complete)\\] (?<summary>[^\\r\\n]+)$") ][0]) as $status
    | ($service == "Claude Code" and any(.background_tasks | arrays | .[];
        objects | .type == "subagent" and (.status == "running" or .status == "pending"))) as $child_pending
    | if $child_pending and $status.state == "complete" then
        ["⏳ Waiting for subagents", "The parent will continue when the delegated work returns."]
      elif $status and ($status.summary | oneline | length > 0) then
        {
          approval: ["🔔 Approval needed", "Review the workflow plan to continue."],
          answer: ["💬 Answer needed", "Reply in the session to continue."],
          subagent: ["⏳ Waiting for subagents", "The parent will continue when the delegated work returns."],
          complete: ["✅ Work complete", "The requested workflow finished."]
        }[$status.state]
        | .[1] = ([$status.summary | shareable_line][0] // .[1])
      elif $child_pending then
        ["⏳ Waiting for subagents",
          if $response.excerpt == "" then "The parent will continue when the delegated work returns." else $response.excerpt end]
      else
        ["ℹ️ Response ended", if $response.excerpt == "" then "Check the session for details." else $response.excerpt end]
      end;

  (if .hook_event_name == "Stop" then stop_status
   elif .hook_event_name == "PermissionRequest" and $service == "Codex" then
     ["🔔 Approval needed", "Review the Codex tool permission request"
       + (if (.tool_name | strings // "") | test("^[A-Za-z0-9_-]{1,64}$") then " (" + .tool_name + ")" else "" end)
       + " to continue."]
   elif .hook_event_name == "Notification" then
     [ (if .notification_type == "permission_prompt" then "🔔 Approval needed"
        elif .notification_type == "elicitation_dialog" or .notification_type == "elicitation_url_dialog"
          or .notification_type == "agent_needs_input" then "💬 Answer needed"
        else "🔔 Notification" end),
       ([(.message // "") | response_lines | .excerpt | select(length > 0)][0] // "Check the session for details.") ]
   else ["ℹ️ Notification", "Check the session for details."] end) as [$title, $body]
  | {
      service: $service,
      text: ($title + "\n" + ($body | slack_text) + "\n" + ($project | slack_text)
        + " @ " + ($branch | slack_text) + " (session " + ($session | slack_text) + ")")
    }
    + (if $repo != "" then {repo: $repo} else {} end)
    + (if $pane_url != "" then {pane_url: $pane_url} else {} end)
' <<< "$payload" 2>/dev/null) || exit 0

# Pass the credential through a file descriptor to keep it out of curl's arguments.
# A relay outage must not block the agent session beyond the request timeout.
curl --disable --noproxy '*' --silent --max-time 10 --fail -X POST \
  -H 'Content-Type: application/json' \
  -H @/dev/fd/3 \
  --data "$json" \
  "http://127.0.0.1:$((10#$port))/notify" \
  3<<<"Authorization: Bearer $token" >/dev/null 2>&1 || true

exit 0
