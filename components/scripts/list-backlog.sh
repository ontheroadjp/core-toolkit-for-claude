#!/usr/bin/env bash
# Classify the open issues of the current repository for /triage-issues and /work-multi-auto (issues #693, #700). Read-only.
#
# Usage: list-backlog.sh [--exclude <issue number>]...
#   --exclude   treat an issue as out of scope (not ready, skipped); its dependents become held
#
# Prints one JSON object. Every issue is in exactly one list, ordered by number:
#   runnable   no open blocker; "unblocks" lists the waiting issues behind it
#   waiting    every open blocker is runnable or waiting; "blockers" lists the direct ones
#   held       cannot be reached by finishing other issues; "reasons" has one entry per obstacle:
#              cycle | blocked-by-cycle | external-blocker | blocked-by-excluded |
#              blocked-by-held | unlisted-blocker | blockers-truncated
#   excluded   label:<name> | management:sub-issues | management:task-list | requested
#
#   children lists local open child numbers (including excluded ones) for presentation after classification.
# Exit: 0 printed / 2 usage, gh failure, unexpected answer, or more issues than one listing holds
set -euo pipefail

readonly LIST_LIMIT=1000
readonly EXCLUDED_LABELS='["pending", "agenda"]'

die() {
    printf 'list-backlog.sh: %s\n' "$*" >&2
    exit 2
}

excluded_numbers=''
while [ "$#" -gt 0 ]; do
    [ "$1" = --exclude ] || die "unknown argument: $1"
    [[ "${2:-}" =~ ^[1-9][0-9]*$ ]] || die '--exclude needs an issue number'
    excluded_numbers+="${excluded_numbers:+,}$2"
    shift 2
done

command -v jq >/dev/null 2>&1 || die 'jq is required'

issues="$(gh issue list --state open --limit "$LIST_LIMIT" \
    --json number,title,url,body,labels,author,updatedAt,parent,subIssues,blockedBy)" \
    || die 'gh issue list failed'

# Blockers are matched by URL because another repository can use the same issue number.
# shellcheck disable=SC2016  # jq program; $ must stay literal
readonly CLASSIFY='
def require(condition; $message): if condition then . else error($message) end;
def repository: sub("/issues/[0-9]+$"; "");

def checked:
  require(type == "array"; "expected an array of issues")
  | require(length < $limit; "\($limit) or more open issues; the list may be incomplete")
  | map(
      require((.number | type) == "number" and (.url | type) == "string"
              and (.labels | type) == "array" and (.subIssues.totalCount | type) == "number"
              and (.blockedBy.totalCount | type) == "number" and (.blockedBy.nodes | type) == "array";
              "unexpected issue fields")
      | require(has("parent") and (.parent == null or
                ((.parent.number | type) == "number" and (.parent.url | type) == "string"));
                "unexpected parent fields")
      | require(all(.blockedBy.nodes[]; (.url | type) == "string" and (.state | IN("OPEN", "CLOSED")));
                "unexpected blockedBy fields"));

def exclusion:
  ([.labels[].name | select(IN($labels[]))] | first) as $label
  | if $label then "label:\($label)"
    elif .number | IN($requested[]) then "requested"
    elif .subIssues.totalCount > 0 then
      if .children == [] then "management:sub-issues" else null end
    elif (.body // "") | test("(^|\n)[ \t]*[-*+] \\[ \\][ \t]+([\\w.-]+/[\\w.-]+)?(#|https?://[^ \t\r\n]+/issues/)[0-9]+")
      then "management:task-list"
    else null end;

# Every URL that can be reached from $start through $graph; $start itself only when it is on a cycle.
def reachable($graph; $start):
  {seen: {}, todo: ($graph[$start] // [])}
  | until(.todo == [];
      .todo[0] as $url
      | .todo |= .[1:]
      | if .seen[$url] then . else .seen[$url] = true | .todo += ($graph[$url] // []) end)
  | .seen;

def summary: {number, title, url, labels: [.labels[].name], author: .author.login,
              parent: .parent.number, children: [.children[].number], updatedAt};

checked
| sort_by(.number)
# Reverse the complete open listing, not the potentially truncated subIssues.nodes (#812).
| (map(select(.parent)) | group_by(.parent.url) | map({key: .[0].parent.url, value: .}) | from_entries) as $children
| map(.children = ($children[.url] // [])
      | require((.children | length) <= .subIssues.totalCount; "inconsistent child count"))
| map(. + {excluded: exclusion,
           truncated: (.blockedBy.totalCount > (.blockedBy.nodes | length)),
           open: [.blockedBy.nodes[] | select(.state == "OPEN") | .url]})
| map(select(.excluded | not)) as $eligible
# Grow the set of issues that can be finished; whatever never enters it is held.
| ({ok: {}, grown: true}
   | until(.grown | not;
       .ok as $ok
       | [$eligible[] | select(($ok[.url] | not) and (.truncated | not) and all(.open[]; $ok[.])
                              and (.children == [] or any(.children[]; $ok[.url]))) | .url] as $new
       | .ok += ($new | map({key: ., value: true}) | from_entries)
       | .grown = ($new != []))
   | .ok) as $ok
| map(if (.excluded | not) and .children != [] and (any(.children[]; $ok[.url]) | not)
      then .excluded = "management:sub-issues" else . end)
| INDEX(.url) as $by_url
| map(select(.excluded | not)) as $candidates
| ($candidates | INDEX(.url)) as $candidate
| ($candidates | map({key: .url, value: [.open[] | select($candidate[.])]}) | from_entries) as $graph
| ($candidates | map({key: .url, value: reachable($graph; .url)}) | from_entries) as $behind
| def on_cycle($url): $behind[$url][$url] // false;
  def unblocks: .url as $url | [$candidates[] | select($ok[.url] and $behind[.url][$url]) | .number];
  def obstacle($own; $blocker):
    if $candidate[$blocker] then
      if $behind[$blocker][$own] then "cycle"
      elif on_cycle($blocker) or any($behind[$blocker] | keys[]; on_cycle(.)) then "blocked-by-cycle"
      else "blocked-by-held" end
    elif $by_url[$blocker] then "blocked-by-excluded"
    elif ($blocker | repository) != ($own | repository) then "external-blocker"
    else "unlisted-blocker" end;
  {
    runnable: [$candidates[] | select($ok[.url] and .open == []) | summary + {unblocks: unblocks}],
    waiting: [$candidates[] | select($ok[.url] and .open != [])
              | summary + {blockers: [.open[] | $by_url[.].number], unblocks: unblocks}],
    held: [$candidates[] | select($ok[.url] | not) | .url as $own
           | summary + {reasons: (
               (if .truncated then [{type: "blockers-truncated", blocker: null}] else [] end)
               + [.open[] | select($ok[.] | not) | {type: obstacle($own; .), blocker: .}])}],
    excluded: [.[] | select(.excluded) | summary + {reason: .excluded}]
  }
'

jq --argjson limit "$LIST_LIMIT" --argjson labels "$EXCLUDED_LABELS" \
    --argjson requested "[$excluded_numbers]" "$CLASSIFY" <<<"$issues" \
    || die 'the answer of gh issue list could not be classified'
