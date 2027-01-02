#!/usr/bin/env bash
# A fake gh answers with the JSON shape observed from gh 2.102, so no real issue is read.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="${REPO_DIR}/components/scripts/list-backlog.sh"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT
export FAKE="$TMP_DIR"

failures=0
pass() { printf 'PASS: %s\n' "$1"; }
fail() { printf 'FAIL: %s\n' "$1"; failures=$((failures + 1)); }

mkdir -p "${TMP_DIR}/bin"
cat > "${TMP_DIR}/bin/gh" <<'GH'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "$FAKE/calls"
[ "$1 $2" = 'issue list' ] || { echo "unexpected gh call: $*" >&2; exit 1; }
[ ! -e "$FAKE/broken" ] || { echo 'gh: not logged in' >&2; exit 1; }
cat "$FAKE/issues.json"
GH
chmod +x "${TMP_DIR}/bin/gh"
PATH="${TMP_DIR}/bin:$PATH"

# issues <number>[|key=value[;key=value]...]...: keys are label, subs, body, by and more. "by" is a comma
# list of blockers: open 12, closed 12x, or other/repo#12. "more" adds blockers missing from nodes.
issues() {
    printf '%s\n' "$@" | jq -R '
      def url($repo; $number): "https://github.com/\($repo)/issues/\($number)";
      def blocker:
        if test("#") then split("#") | {url: url(.[0]; .[1]), state: "OPEN", number: (.[1] | tonumber)}
        elif endswith("x") then rtrimstr("x") | {url: url("acme/app"; .), state: "CLOSED", number: tonumber}
        else {url: url("acme/app"; .), state: "OPEN", number: tonumber} end;
      split("|") as [$number, $fields]
      | [($fields // "") | split(";")[] | select(. != "") | capture("^(?<key>[a-z]+)=(?<value>.*)$")] | from_entries as $f
      | [($f.by // "") | split(",")[] | select(. != "") | blocker] as $by
      | {number: ($number | tonumber), title: "Issue \($number)", url: url("acme/app"; $number),
         body: (($f.body // "") | gsub("\\\\n"; "\n")), labels: [$f.label // empty | {name: .}],
         author: {login: "octo"}, updatedAt: "2026-01-01T00:00:00Z",
         parent: (if $f.parent then ($f.parent | blocker) else null end),
         subIssues: {nodes: [], totalCount: (($f.subs // "0") | tonumber)},
         blockedBy: {nodes: $by, totalCount: (($by | length) + (($f.more // "0") | tonumber))}}
    ' | jq -s . > "$TMP_DIR/issues.json"
}

# expect <description> <jq filter over the output> <expected compact JSON> [script argument...]
expect() {
    local description=$1 filter=$2 expected=$3 actual
    shift 3
    actual="$(bash "$SCRIPT" "$@" 2>&1 | jq -c "$filter" 2>&1 || true)"
    if [ "$actual" = "$expected" ]; then
        pass "$description"
    else
        fail "$description (expected $expected, got $actual)"
    fi
}

expect_exit_2() {
    local description=$1 status=0
    shift
    bash "$SCRIPT" "$@" >"$TMP_DIR/out" 2>/dev/null || status=$?
    if [ "$status" -eq 2 ] && [ ! -s "$TMP_DIR/out" ]; then
        pass "$description"
    else
        fail "$description (exit $status)"
    fi
}

LISTS='map_values(map(.number))'
REASONS='.held | map([.number, .reasons[].type])'

issues '1' '2|label=pending' '3|label=agenda' '4|subs=2' '5|body=Children\n- [ ] #1' '6|label=pending-review' \
    '7|body=- [ ] Fix the regression from #1' '8|body=- [x] #1'
expect 'out-of-scope issues are excluded, similar ones are kept' "$LISTS" \
    '{"runnable":[1,6,7,8],"waiting":[],"held":[],"excluded":[2,3,4,5]}'
expect 'every exclusion has its reason' '.excluded | map(.reason)' \
    '["label:pending","label:agenda","management:sub-issues","management:task-list"]'

issues '50|subs=2;body=- [ ] #51' '51|parent=50' '52|parent=50;label=pending' '53|by=50'
expect 'native parent retains both open children for triage' '.runnable | map([.number,.children])' '[[50,[51,52]],[51,[]]]'
expect 'excluding the only ready child also holds dependents' "$LISTS" \
    '{"runnable":[],"waiting":[],"held":[53],"excluded":[50,51,52]}' --exclude 51
issues '54|subs=2' '55|parent=54' '56|parent=54'
expect 'ready sibling keeps parent visible with excluded non-pending child' \
    '[(.runnable | map([.number,.children])), (.excluded | map([.number,.reason]))]' \
    '[[[54,[55,56]],[55,[]]],[[56,"requested"]]]' --exclude 56

issues '60|subs=1' '61|parent=60;label=pending' '62|subs=1' '63|parent=62;by=61'
expect 'pending and held children cannot make a parent ready' "$LISTS" \
    '{"runnable":[],"waiting":[],"held":[63],"excluded":[60,61,62]}'

issues '10|by=11' '11|by=12' '12' '13|by=99x'
expect 'dependencies wait for their blockers and closed blockers are ignored' "$LISTS" \
    '{"runnable":[12,13],"waiting":[10,11],"held":[],"excluded":[]}'
expect 'unblocks covers direct and indirect waiting issues' '.runnable | map(.unblocks)' '[[10,11],[]]'
expect 'waiting issues name their direct blockers' '.waiting | map(.blockers)' '[[11],[12]]'
expect 'an excluded blocker holds everything behind it' "$REASONS" \
    '[[10,"blocked-by-held"],[11,"blocked-by-excluded"]]' --exclude 12

issues '20|by=21' '21|by=20' '22|by=20' '23|by=22' '24|by=24' '25'
expect 'cycle members differ from the issues behind them' "$REASONS" \
    '[[20,"cycle"],[21,"cycle"],[22,"blocked-by-cycle"],[23,"blocked-by-cycle"],[24,"cycle"]]'
expect 'a cycle does not stop unrelated issues' '.runnable | map(.number)' '[25]'

issues '30' '31|by=other/repo#30' '32|by=31' '33|by=77' '34|more=1'
expect 'a blocker in another repository is not mistaken for the same number here' "$REASONS" \
    '[[31,"external-blocker"],[32,"blocked-by-held"],[33,"unlisted-blocker"],[34,"blockers-truncated"]]'
expect 'the external blocker is reported by URL' '.held[0].reasons[0].blocker' '"https://github.com/other/repo/issues/30"'

issues '40' '41|by=40' '42|by=40,43' '43|label=pending'
expect 'unblocks leaves out held issues' '[.runnable[0].unblocks, (.held | map(.number))]' '[[41],[42]]'

printf '[]\n' > "$TMP_DIR/issues.json"
expect 'no open issue gives empty lists' "$LISTS" '{"runnable":[],"waiting":[],"held":[],"excluded":[]}'

expect_exit_2 'an unknown argument is rejected' --all
expect_exit_2 'an exclusion needs a number' --exclude '#1'
printf '[{"number": 1}]\n' > "$TMP_DIR/issues.json"
expect_exit_2 'an unexpected answer is not guessed'
jq -n '[range(1; 1001) | {number: ., title: "t", url: "https://github.com/acme/app/issues/\(.)", body: "", labels: [],
  author: null, updatedAt: "", parent: null, subIssues: {totalCount: 0}, blockedBy: {nodes: [], totalCount: 0}}]' \
    > "$TMP_DIR/issues.json"
expect_exit_2 'a listing that may be cut off is rejected'
touch "$TMP_DIR/broken"
expect_exit_2 'a gh failure is reported'

if grep -qv '^issue list ' "$TMP_DIR/calls"; then
    fail 'only issues are listed'
else
    pass 'only issues are listed'
fi

if [ "$failures" -gt 0 ]; then
    printf '\n%d list-backlog test(s) failed.\n' "$failures"
    exit 1
fi
printf '\nAll list-backlog tests passed.\n'
