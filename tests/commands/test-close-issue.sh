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

# Extract the reference decision script from the command spec.
awk '/^```bash close-issue-plan$/{f=1;next} /^```$/{f=0} f' "$CMD" > "$TMP/plan.sh"
if [ -s "$TMP/plan.sh" ]; then pass 'decision script extracted from command spec'; else fail 'decision script extracted from command spec'; fi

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
  set +e
  OUT=$(PATH="$TMP/bin:$PATH" bash "$TMP/plan.sh" "$1" 2>/dev/null)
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
expect 'child with all siblings closed closes target and parent' $'CLOSE 10\nCLOSE 1' 0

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
expect 'parent with all sub-issues closed is closed' 'CLOSE 1' 0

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
expect 'not planned sibling counts as closed and reason is noted' $'ALREADY_CLOSED 10\nNOTE 11 not_planned\nCLOSE 1' 0

# 7. chain upward: grandparent closed after parent
new_case c8
issue x 10 open; issue x 1 open; issue x 100 open
subs 10; subs 1 "$(sub 10 open)"; subs 100 "$(sub 1 open)"; parent 10 1; parent 1 100
run_plan 10
expect 'chain closes parent and grandparent in order' $'CLOSE 10\nCLOSE 1\nCLOSE 100' 0

# 8. chain stops at ancestor with open sibling
new_case c9
issue x 10 open; issue x 1 open; issue x 100 open
subs 10; subs 1 "$(sub 10 open)"; subs 100 "$(sub 1 open)" "$(sub 2 open)"; parent 10 1; parent 1 100
run_plan 10
expect 'chain holds ancestor with open sibling' $'CLOSE 10\nCLOSE 1\nHOLD 100 OPEN 2' 0

# Command-spec contract.
assert_contains "$CMD" '# /close-issue' 'close-issue command exists'
assert_contains "$SKILL" 'name: close-issue' 'close-issue skill exists'
assert_contains "$SKILL" 'Read `commands/close-issue.md`' 'close-issue skill reads its command'
assert_contains "$CMD" '親 issue を close する前にユーザー確認を挟まない' 'close-issue asks no confirmation before closing a parent'
assert_contains "$CMD" '`tool:gh_issue_write:<親番号>`' 'parent closes are pre-approved by caller plan numbers'
assert_contains "$CMD" 'hook は変更せず' 'close-issue keeps hook allowlist unchanged'
assert_contains "$CMD" '`/work` のルーティングには組み込まない' 'close-issue is not routed by work'
assert_contains "$TASK" '親 chain（`commands/close-issue.md` の事前承認）' 'task.md plan resolves and lists the parent chain'
assert_contains "$TASK" '`tool:gh_issue_write:<親番号>`' 'task.md approves parent numbers via gh_issue_write'
assert_contains "$TASK" '`commands/close-issue.md` を issue 番号で実行する' 'task.md Phase 3 calls close-issue after merge'
assert_contains "$REVIEW_MERGE" '`commands/close-issue.md`' 'review-merge calls close-issue'
assert_contains "$REVIEW_MERGE" '親 chain' 'review-merge resolves the parent chain'
assert_contains "$TASK_MANAGER" '`commands/close-issue.md`' 'task-manager calls close-issue after each merge'
assert_absent "$WORK" 'close-issue' 'work routing does not include close-issue'

if [ "$failures" -ne 0 ]; then printf '\n%s failure(s)\n' "$failures"; exit 1; fi
printf '\nAll tests passed\n'
