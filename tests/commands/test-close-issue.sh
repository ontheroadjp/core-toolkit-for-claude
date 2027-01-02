#!/usr/bin/env bash
# shellcheck disable=SC2016  # assertion strings intentionally contain literal Markdown backticks
set -euo pipefail

REPO_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
CMD="$REPO_DIR/components/commands/close-issue.md"
SKILL="$REPO_DIR/components/skills/close-issue/SKILL.md"
TASK="$REPO_DIR/components/commands/task.md"
REVIEW_MERGE="$REPO_DIR/components/commands/review-merge.md"
TASK_MANAGER="$REPO_DIR/components/commands/task-manager.md"
WORK="$REPO_DIR/components/commands/work.md"
NEW_ISSUE="$REPO_DIR/components/commands/new-issue.md"

failures=0
pass() { printf 'PASS: %s\n' "$1"; }
fail() { printf 'FAIL: %s\n' "$1"; failures=$((failures + 1)); }

assert_contains() {
  if rg -q --fixed-strings -- "$2" "$1"; then pass "$3"; else fail "$3"; fi
}
assert_absent() {
  if rg -q --fixed-strings -- "$2" "$1"; then fail "$3"; else pass "$3"; fi
}

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

plan="$REPO_DIR/components/scripts/close-issue-plan.sh"
criteria() { python3 -IB "$REPO_DIR/components/scripts/parent-done-criteria.py"; }
items=$'- [ ] first\n- second\n  detail'
if [[ $(printf '## Done Criteria\n%s\n## Notes\n- ignored\n' "$items" | criteria) == "$items" ]]; then
  pass 'criteria only'
else
  fail 'criteria only'
fi
for body in missing '## Done Criteria' $'## Done Criteria\nunknown' $'## Done Criteria\n- a\n## Done Criteria\n- b'; do
  if criteria <<< "$body" 2>/dev/null; then fail 'invalid criteria'; else pass 'hold parent'; fi
done

# Mock gh: serves fixtures from $FIXTURES for `gh api repos/:owner/:repo/issues/<N>[/parent|/sub_issues]`.
mkdir -p "$TMP/bin"
cat > "$TMP/bin/gh" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
[ "$1" = "api" ] || exit 64
path=${2#repos/:owner/:repo/issues/}
file="$FIXTURES/${path//\//_}.json"
if [ -f "$file" ]; then cat "$file"; else echo "gh: Not Found (HTTP 404)" >&2; exit 1; fi
MOCK
chmod +x "$TMP/bin/gh"

new_case() { FIXTURES="$TMP/$1"; mkdir -p "$FIXTURES"; export FIXTURES; }
issue() { printf '{"number":%s,"state":"%s"}\n' "$2" "$3" > "$FIXTURES/$2.json"; : "$1"; }
subs() { local n=$1; shift; printf '[%s]\n' "$(IFS=,; echo "$*")" > "$FIXTURES/${n}_sub_issues.json"; }
sub() { # number state [reason]
  if [ -n "${3:-}" ]; then printf '{"number":%s,"state":"%s","state_reason":"%s"}' "$1" "$2" "$3"
  else printf '{"number":%s,"state":"%s","state_reason":null}' "$1" "$2"; fi
}
parent() { printf '{"number":%s}\n' "$2" > "$FIXTURES/${1}_parent.json"; }

run_plan() { # sets OUT and RC
  local issue_arg=$1
  shift
  set +e
  OUT=$(PATH="$TMP/bin:$PATH" bash "$plan" "$issue_arg" "$@" 2>/dev/null)
  RC=$?
  set -e
}
expect() { # description, expected output, expected rc
  if [ "$OUT" = "$2" ] && [ "$RC" = "$3" ]; then pass "$1"; else fail "$1 (rc=$RC out=$(printf '%s' "$OUT" | tr '\n' '|'))"; fi
}

# 1. child with all siblings closed: close parent
new_case c1
issue x 10 open; issue x 1 open; subs 10 ; subs 1 "$(sub 10 open)" "$(sub 11 closed)"; parent 10 1
run_plan 10
expect 'child with all siblings closed closes target and asks to check parent' $'CLOSE 10\nCHECK_PARENT 1' 0

# 2. child with open siblings: parent untouched
new_case c2
issue x 10 closed; issue x 1 open; subs 10; subs 1 "$(sub 10 closed)" "$(sub 11 open)"; parent 10 1
run_plan 10
expect 'child with open siblings holds parent and lists siblings' $'ALREADY_CLOSED 10\nHOLD 1 OPEN 11' 0

# 3. parent with open sub-issue: stop
new_case c3
issue x 1 open; subs 1 "$(sub 10 closed)" "$(sub 11 open)" "$(sub 12 open)"
run_plan 1
expect 'parent with open sub-issues stops and lists them' 'STOP 1 OPEN_SUB_ISSUES 11,12' 2

# 4. parent with all sub-issues closed: close it
new_case c4
issue x 1 open; subs 1 "$(sub 10 closed)" "$(sub 11 closed)"
run_plan 1
expect 'parent with all sub-issues closed is checked before closing' 'CHECK_PARENT 1' 0

# 5. no parent, no sub-issues: open -> close; closed -> nothing
new_case c5
issue x 5 open; subs 5
run_plan 5
expect 'standalone open issue is closed' 'CLOSE 5' 0
new_case c6
issue x 6 closed; subs 6
run_plan 6
expect 'standalone closed issue is reported and untouched' 'ALREADY_CLOSED 6' 0

# 6. not planned counts as closed and is reported
new_case c7
issue x 10 closed; issue x 1 open; subs 10; subs 1 "$(sub 10 closed completed)" "$(sub 11 closed not_planned)"; parent 10 1
run_plan 10
expect 'not planned sibling counts as closed and reason is noted' $'ALREADY_CLOSED 10\nNOTE 11 not_planned\nCHECK_PARENT 1' 0

# 7. chain upward: grandparent closed after parent
new_case c8
issue x 10 open; issue x 1 open; issue x 100 open
subs 10; subs 1 "$(sub 10 open)"; subs 100 "$(sub 1 open)"; parent 10 1; parent 1 100
run_plan 10
expect 'chain stops at the first parent that needs a criteria check' $'CLOSE 10\nCHECK_PARENT 1' 0

# 8. chain stops at ancestor with open sibling
new_case c9
issue x 10 open; issue x 1 open; issue x 100 open
subs 10; subs 1 "$(sub 10 open)"; subs 100 "$(sub 1 open)" "$(sub 2 open)"; parent 10 1; parent 1 100
run_plan 10
expect 'chain stops at the first parent that needs a criteria check even with a higher open sibling' $'CLOSE 10\nCHECK_PARENT 1' 0

# 9. re-run after the parent was closed continues upward
new_case c10
issue x 1 closed; issue x 100 open
subs 1 "$(sub 10 closed)"; subs 100 "$(sub 1 closed)" "$(sub 2 open)"; parent 1 100
run_plan 1
expect 're-run for a closed parent continues to the ancestor' $'ALREADY_CLOSED 1\nHOLD 100 OPEN 2' 0
new_case c11
issue x 1 closed; issue x 100 open
subs 1 "$(sub 10 closed)"; subs 100 "$(sub 1 closed)"; parent 1 100
run_plan 1
expect 're-run for a closed parent asks to check the ancestor' $'ALREADY_CLOSED 1\nCHECK_PARENT 100' 0

# 10. pre-resolved parent chain passed as 2nd arg avoids calling /parent API (#583)
new_case c12
issue x 10 open; issue x 1 open; issue x 100 open
subs 10; subs 1 "$(sub 10 open)"; subs 100 "$(sub 1 open)"
# Note: no parent fixtures created — /parent API would 404 if called.
run_plan 10 "1,100"
expect 'pre-resolved parent chain skips /parent API and checks parent' $'CLOSE 10\nCHECK_PARENT 1' 0
issue x 1 closed; subs 1 "$(sub 10 closed)"
run_plan 1 "100"
expect 'pre-resolved remaining parent chain continues to ancestor without /parent API' $'ALREADY_CLOSED 1\nCHECK_PARENT 100' 0
new_case c13
issue x 5 open; subs 5; parent 5 999
run_plan 5 "none"
expect 'explicit none parent chain skips /parent API completely' 'CLOSE 5' 0

# 11. parent /sub_issues API failure must fail fast (set -e preserved inside check_parent)
new_case c14
issue x 10 open; subs 10; parent 10 1
# Intentionally omit 1_sub_issues.json so api 1 /sub_issues fails with exit 1.
run_plan 10
if [ "$RC" -ne 0 ] && [ "$OUT" = "CLOSE 10" ]; then
  pass 'parent /sub_issues API failure exits non-zero without false CHECK_PARENT/ALREADY_CLOSED (walk mode)'
else
  fail "parent /sub_issues API failure exits non-zero (walk mode) (rc=$RC out=$(printf '%s' "$OUT" | tr '\n' '|'))"
fi
run_plan 10 "1"
if [ "$RC" -ne 0 ] && [ "$OUT" = "CLOSE 10" ]; then
  pass 'parent /sub_issues API failure exits non-zero without false CHECK_PARENT/ALREADY_CLOSED (pre-resolved mode)'
else
  fail "parent /sub_issues API failure exits non-zero (pre-resolved mode) (rc=$RC out=$(printf '%s' "$OUT" | tr '\n' '|'))"
fi

# 12. top-level parent already closed exits 0 in both walk and pre-resolved modes
new_case c15
issue x 10 open; issue x 1 closed
subs 10; subs 1 "$(sub 10 open)"; parent 10 1
run_plan 10
expect 'top-level already-closed parent exits 0 (walk mode)' $'CLOSE 10\nALREADY_CLOSED 1' 0
run_plan 10 "1"
expect 'top-level already-closed parent exits 0 (pre-resolved mode)' $'CLOSE 10\nALREADY_CLOSED 1' 0

# Command-spec contract.
assert_contains "$CMD" '# /close-issue' 'close-issue command exists'
assert_contains "$SKILL" 'name: close-issue' 'close-issue skill exists'
assert_contains "$SKILL" 'Read `commands/close-issue.md`' 'close-issue skill reads its command'
assert_contains "$CMD" '完了条件が全て達成されている親を close する前にユーザー確認を挟まない' 'close-issue asks no confirmation before closing a parent whose criteria are met'
assert_contains "$CMD" '## 親の完了条件チェック' 'close-issue defines the parent Done Criteria check'
assert_contains "$CMD" '「完了条件なし」として保留する' 'close-issue holds a parent without Done Criteria'
assert_contains "$CMD" '全項目が「達成」の場合だけ close する' 'close-issue closes a parent only when every criterion is met'
assert_contains "$SKILL" 'hold the parent and report' 'close-issue skill holds a parent on unmet criteria'
assert_contains "$NEW_ISSUE" '親issueの `Done Criteria` は必須とする' 'new-issue requires Done Criteria on parent issues'
assert_contains "$CMD" '呼び出し元が merge 後に解決して渡した親 chain の番号に限る' 'parent closes are limited to the numbers the caller resolved and passed'
assert_contains "$CMD" 'hook の番号スコープ分岐は変更しない' 'close-issue keeps the hook number-scope branches unchanged'
assert_contains "$CMD" '`/work` のルーティングには組み込まない' 'close-issue is not routed by work'
assert_contains "$REVIEW_MERGE" 'その番号だけを `close-issue` に渡して close する' 'review-merge closes only the parent chain numbers it resolved at close time'
assert_absent "$TASK" '解決した親 chain の `tool:gh_issue_write:<親番号>`' 'task.md no longer documents verifier-appended parent numbers (issue #550)'
assert_contains "$REVIEW_MERGE" '`commands/close-issue.md` を issue 番号で実行する' 'review-merge calls close-issue after merge'
assert_contains "$REVIEW_MERGE" '`commands/close-issue.md`' 'review-merge calls close-issue'
assert_contains "$REVIEW_MERGE" '親 chain' 'review-merge resolves the parent chain'
assert_contains "$TASK_MANAGER" '`commands/review-merge.md` を完全に Read' 'task-manager Phase 3 delegates merge and close-issue to review-merge.md'
assert_absent "$WORK" 'close-issue' 'work routing does not include close-issue'

if [ "$failures" -ne 0 ]; then printf '\n%s failure(s)\n' "$failures"; exit 1; fi
printf '\nAll tests passed\n'
