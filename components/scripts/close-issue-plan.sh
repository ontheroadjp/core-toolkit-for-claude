#!/usr/bin/env bash
set -euo pipefail
issue=$1
parent_chain=${2:-}
api() { gh api "repos/:owner/:repo/issues/$1$2"; }
open_list() { jq -r '[.[] | select(.state == "open") | .number] | join(",")'; }
notes() { jq -r '.[] | select(.state == "closed" and .state_reason == "not_planned") | "NOTE \(.number) not_planned"'; }

target_state=$(api "$issue" "" | jq -r .state)
subs=$(api "$issue" "/sub_issues")
open_subs=$(printf '%s' "$subs" | open_list)
if [ -n "$open_subs" ]; then
  printf 'STOP %s OPEN_SUB_ISSUES %s\n' "$issue" "$open_subs"
  exit 2
fi
printf '%s' "$subs" | notes

if [ "$target_state" != "open" ]; then
  printf 'ALREADY_CLOSED %s\n' "$issue"
elif [ "$(printf '%s' "$subs" | jq 'length')" -gt 0 ]; then
  printf 'CHECK_PARENT %s\n' "$issue"
  exit 0
else
  printf 'CLOSE %s\n' "$issue"
fi

check_parent() {
  local parent=$1 siblings open_sib parent_state
  stop_walk=0
  siblings=$(api "$parent" "/sub_issues")
  open_sib=$(printf '%s' "$siblings" | jq -r --argjson cur "$cur" '[.[] | select(.state == "open" and .number != $cur) | .number] | join(",")')
  printf '%s' "$siblings" | notes
  if [ -n "$open_sib" ]; then
    printf 'HOLD %s OPEN %s\n' "$parent" "$open_sib"
    stop_walk=1
    return 0
  fi
  parent_state=$(api "$parent" "" | jq -r .state)
  if [ "$parent_state" = "open" ]; then
    printf 'CHECK_PARENT %s\n' "$parent"
    stop_walk=1
    return 0
  fi
  printf 'ALREADY_CLOSED %s\n' "$parent"
  cur=$parent
}

cur=$issue
if [ "$parent_chain" = "none" ]; then
  :
elif [ -n "$parent_chain" ]; then
  IFS=',' read -r -a _parents <<< "$parent_chain"
  for parent in "${_parents[@]}"; do
    [ -n "$parent" ] || continue
    check_parent "$parent"
    if [ "$stop_walk" -eq 1 ]; then break; fi
  done
else
  while parent=$(api "$cur" "/parent" 2>/dev/null | jq -r .number); do
    check_parent "$parent"
    if [ "$stop_walk" -eq 1 ]; then break; fi
  done
fi
