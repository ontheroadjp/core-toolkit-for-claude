#!/usr/bin/env bash
# Tests for pending-log.sh with real repositories, worktrees and a real origin.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$REPO_DIR/components/scripts/pending-log.sh"
TMP_DIR="$(mktemp -d)"
TMP_DIR="$(cd "$TMP_DIR" && pwd -P)"
trap 'rm -rf "${TMP_DIR:?}"' EXIT
export GIT_CONFIG_GLOBAL="$TMP_DIR/gitconfig" CLAUDE_CODE_KIT_SESSION_ID=pending-log-test CLAUDE_CODE_KIT_TMP_ROOT="$TMP_DIR/kit-tmp"
git config --global user.name tester
git config --global user.email test-fixture.invalid
git config --global init.defaultBranch main

failures=0
check() {
    local description=$1
    shift
    if "$@"; then
        printf 'PASS: %s\n' "$description"
    else
        printf 'FAIL: %s\n%s\n' "$description" "$OUT"
        failures=$((failures + 1))
    fi
}
not() { ! "$@"; }

OUT="" CODE=0
run() {
    CODE=0
    OUT="$(bash "$SCRIPT" "$@" 2>&1)" || CODE=$?
}
refused() { [ "$CODE" -eq 2 ]; }
has() { grep -qF -- "$1" <<<"$OUT"; }
row() { grep -qE -- "$1" <<<"$OUT"; }

# mistake <summary> <issue_pr>, stop <summary> <issue_pr>: write an entry file and print its path.
mistake() {
    cat >"$TMP_DIR/entry" <<ENTRY
### $1
date: 2026-12-29
agent: 親
workflow: task
step: task Phase 1
issue_pr: $2
category: other
detected_by: self
what_happened: \`a & b\` と \\1 が "残る": $1
root_cause: 不明
impact: なし
preventable_by: none
improvement: なし
status: open
ENTRY
    printf '%s' "$TMP_DIR/entry"
}
stop() {
    cat >"$TMP_DIR/entry" <<ENTRY
### $1
date: 2026-12-29
workflow: task
stopped_at: Phase 0
issue_pr: $2
stop_type: other
stop_reason: x
was_necessary: yes
could_avoid_by: none
avoidance_idea: なし
user_action: なし
resumed: no
status: open
ENTRY
    printf '%s' "$TMP_DIR/entry"
}
saved_id() { cut -f2 <<<"$OUT"; }

MISTAKES=logs/log_ai_mistakes.md
STOPS=logs/log_workflow_stops.md
count() { grep -cE "^### [0-9-]+ $1\$" "${2:-$MISTAKES}" 2>/dev/null || true; }
pending() { find "$REPO/.git/claude-code-kit/pending-logs" -name '*.md' | wc -l | tr -d ' '; }

# new_repo: a clone with an origin, in $REPO.
number=0
new_repo() {
    number=$((number + 1))
    REPO="$TMP_DIR/repo-$number"
    git init -q --bare "$REPO.origin"
    git clone -q "$REPO.origin" "$REPO" 2>/dev/null
    cd "$REPO"
    git commit -q --allow-empty -m init
    git push -q -u origin main
}
branch() { git switch -q -c "$1" main; }
commit_logs() { git add logs && git commit -q -m logs; }
# merge <branch>: a squash merge as merge-pr.sh leaves it, with the branch deleted.
merge() {
    git switch -q main
    git merge -q --squash "$1" >/dev/null
    git commit -q -m "merge $1"
    git push -q origin main
    git branch -q -D "$1"
}

printf '==> add\n'
new_repo
run add mistakes pre-pr "$(mistake first '#1')"
check 'add saves an entry on main' [ "$CODE" -eq 0 ]
check 'add prints the ID and the issue_pr' row $'^saved\t2026-12-29-[0-9]{9}\t#1$'
first_id="$(saved_id)"
run add mistakes pre-pr "$(mistake first '#1')"
check 'a repeated add returns the same entry' [ "$(saved_id) $(pending)" = "$first_id 1" ]
check 'add does not touch the working tree' [ -z "$(git status --porcelain)" ]

git worktree add -q --detach "$TMP_DIR/worktree"
cd "$TMP_DIR/worktree"
run add stops pre-pr "$(stop 'from a worktree' none)"
check 'add works on a detached HEAD in a linked worktree' [ "$CODE" -eq 0 ]
cd "$REPO"
git worktree remove "$TMP_DIR/worktree"
check 'the entry outlives the worktree' [ "$(pending)" = 2 ]

for value in '#1' 'PR #2' '#1 / PR #2' none; do
    run add mistakes pre-pr "$(mistake "valid $value" "$value")"
    check "issue_pr is accepted: $value" [ "$CODE" -eq 0 ]
done
before="$(pending)"
for value in '' 1 '#0' 'PR 2' '#1, #2' '#1 / PR #2 / PR #3' 'PR #2 / #1' '#1 (PR #2)' unknown; do
    run add mistakes pre-pr "$(mistake invalid "$value")"
    check "issue_pr is refused: '$value'" refused
done
for value in '#1' none; do
    run add mistakes post-pr "$(mistake invalid "$value")"
    check "after the PR was created, issue_pr is refused without its number: $value" refused
done
sed -i.bak '/^impact:/d' "$(mistake 'missing key' '#1')"
run add mistakes pre-pr "$TMP_DIR/entry"
check 'a missing key is refused' refused
sed -i.bak 's/^impact: .*/impact: one\ntwo/' "$(mistake 'two lines' '#1')"
run add mistakes pre-pr "$TMP_DIR/entry"
check 'a value on two lines is refused' refused
sed -i.bak -e '/^date:/d' -e 's/^agent: .*/&\ndate: 2026-12-29/' "$(mistake 'wrong order' '#1')"
run add mistakes pre-pr "$TMP_DIR/entry"
check 'keys in another order are refused' refused
run add mistakes pre-pr "$(mistake '2026-12-29-01 numbered' '#1')"
check 'a heading with a number is refused' refused
run add stops pre-pr "$(mistake 'wrong kind' '#1')"
check 'an entry of the other log is refused' refused
check 'refused entries are not saved' [ "$(pending)" = "$before" ]
for value in '#1' 'PR #2'; do
    run add mistakes post-pr "$(mistake "after $value" "#1 / PR #2")"
done
check 'after the PR was created, a PR number is accepted' [ "$CODE" -eq 0 ]

printf '==> absorb\n'
new_repo
run add mistakes pre-pr "$(mistake own '#1')"
run add mistakes pre-pr "$(mistake foreign '#7 / PR #8')"
run add stops pre-pr "$(stop stopped 'PR #9')"
run absorb '#1'
check 'absorb is refused on main' refused
git switch -q --detach
run absorb '#1'
check 'absorb is refused on a detached HEAD' refused
check 'a refused absorb changes nothing' [ "$(git status --porcelain | wc -l) $(pending)" = '0 3' ]
branch feat/1-a%b
run absorb '#1'
check 'absorb succeeds on a work branch' [ "$CODE" -eq 0 ]
check 'own work is marked' row $'^this-work\tadded\tlogs/log_ai_mistakes.md\t2026-12-29-[0-9]{9} own\t#1$'
check 'other work is marked with its origin' row $'^other-work\tadded\tlogs/log_ai_mistakes.md\t2026-12-29-[0-9]{9} foreign\t#7 / PR #8$'
check 'a stop of other work is marked' row $'^other-work\tadded\tlogs/log_workflow_stops.md\t2026-12-29-[0-9]{9} stopped\tPR #9$'
check 'both logs are created from the templates' [ "$(count own) $(count foreign) $(count stopped "$STOPS")" = '1 1 1' ]
check 'the placeholder of the template is removed' not grep -q '^（まだありません' "$MISTAKES"
# shellcheck disable=SC2016 # literal text of the entry
check 'special characters survive' grep -qF 'what_happened: `a & b` と \1 が "残る": own' "$MISTAKES"
commit_logs
first_output=$OUT
run absorb '#1'
check 'a second absorb changes nothing' [ -z "$(git status --porcelain)" ]
check 'a second absorb still lists every entry' [ "$OUT" = "$first_output" ]
check 'entries stay pending until they are in main' [ "$(pending)" = 3 ]

merge feat/1-a%b
branch feat/2
run absorb '#2'
check 'entries in main are dropped' [ "$(pending)" = 0 ]
check 'entries in main are not added again' [ -z "$(git status --porcelain)$OUT" ]

printf '==> interruption, other branches and abandoned work\n'
new_repo
run add mistakes pre-pr "$(mistake interrupted '#1')"
branch feat/1
store=.git/claude-code-kit/pending-logs
mkdir -p "$store/claimed/feat%2F1"
mv "$store"/new/*.md "$store/claimed/feat%2F1/"
run absorb '#1'
check 'a claim without a log entry is completed' [ "$(count interrupted)" = 1 ]
commit_logs
branch feat/2
run absorb '#2'
check 'an entry of a living branch is held' row $'^held\t.* interrupted\tclaimed by the branch feat/1$'
check 'a held entry is not added' [ ! -e "$MISTAKES" ]
git branch -q -D feat/1
run absorb '#2'
check 'an abandoned entry is taken over' row $'^other-work\tadded\t.* interrupted\t#1$'
check 'a taken-over entry is added once' [ "$(count interrupted) $(pending)" = '1 1' ]

new_repo
for i in 1 2 3 4 5 6 7 8; do run add mistakes pre-pr "$(mistake "parallel $i" none)"; done
for i in 1 2 3; do git worktree add -q -b "feat/$i" "$TMP_DIR/parallel-$i"; done
pids=()
for i in 1 2 3; do
    (cd "$TMP_DIR/parallel-$i" && bash "$SCRIPT" absorb "#$i" >"$TMP_DIR/parallel-$i.out" 2>&1) &
    pids+=("$!")
done
parallel=ok
for pid in "${pids[@]}"; do wait "$pid" || parallel=failed; done
OUT="$(cat "$TMP_DIR"/parallel-?.out)"
check 'parallel absorbs succeed' [ "$parallel" = ok ]
check 'parallel branches take every entry exactly once' \
    [ "$(cat "$TMP_DIR"/parallel-?/"$MISTAKES" 2>/dev/null | grep -E '^### [0-9]' | sed 's/^### [^ ]* //' | sort | tr '\n' ,)" \
    = 'parallel 1,parallel 2,parallel 3,parallel 4,parallel 5,parallel 6,parallel 7,parallel 8,' ]

printf '==> link\n'
new_repo
run add mistakes pre-pr "$(mistake planning none)"
planning="$(saved_id)"
run link '#1' "$planning"
check 'link sets the issue of a named entry' row $'^linked\t'"$planning"$'\t#1$'
run add mistakes pre-pr "$(mistake planning none)"
check 'a repeated add after link returns the same entry' [ "$(saved_id) $(pending)" = "$planning 1" ]
branch feat/1
run absorb '#1'
run add mistakes pre-pr "$(mistake late '#1')"
run add mistakes pre-pr "$(mistake elsewhere '#5')"
commit_logs
run link '#1 / PR #2'
check 'link completes the entries of the issue only' [ "$(grep -c $'^linked\t' <<<"$OUT")" = 2 ]
run link '#1 / PR #3' "$planning"
check 'an existing PR number is never replaced' refused
run link '#4 / PR #3' "$planning"
check 'another issue is refused' refused
run link '#1' 2026-12-29-000000000
check 'an unknown ID is refused' refused

run absorb '#1 / PR #2'
check 'a fix commit completes the pushed entry' grep -qxF 'issue_pr: #1 / PR #2' "$MISTAKES"
check 'a fix commit brings in own entries' [ "$(count late)" = 1 ]
check 'no further other work is taken once the PR exists' row $'^held\t.* elsewhere\tother work, left for the next PR$'
check 'the held entry is not in the log' [ "$(count elsewhere)" = 0 ]

printf '==> a PR that is merged before its number is in the log\n'
new_repo
run add mistakes pre-pr "$(mistake unnumbered '#1')"
branch feat/1
run absorb '#1'
commit_logs
run link '#1 / PR #2'
merge feat/1
branch feat/3
run absorb '#3'
check 'the next PR completes the number and says so' \
    row $'^other-work\tissue_pr-completed\t.* unnumbered\t#1 / PR #2$'
check 'only issue_pr changes in the entry' \
    [ "$(git diff -U0 -- "$MISTAKES" | grep -E '^[-+][^-+]' | tr '\n' ,)" = '-issue_pr: #1,+issue_pr: #1 / PR #2,' ]
check 'the entry is kept until the number is in main' [ "$(pending)" = 1 ]
commit_logs
merge feat/3
branch feat/4
run absorb '#4'
check 'the entry is dropped once the number is in main' [ "$(pending)" = 0 ]

printf '==> a number that was corrected in the branch\n'
new_repo
run add mistakes pre-pr "$(mistake corrected '#1')"
branch feat/1
run absorb '#1'
sed -i.bak 's/^issue_pr: #1$/issue_pr: #1 \/ PR #2/' "$MISTAKES" && rm "$MISTAKES.bak"
run absorb '#1'
check 'a more detailed issue_pr in the log is kept' grep -qxF 'issue_pr: #1 / PR #2' "$MISTAKES"
commit_logs
merge feat/1
branch feat/2
run absorb '#2'
check 'the corrected entry is dropped' [ "$(pending)" = 0 ]

printf '==> logs that cannot take entries\n'
new_repo
run add mistakes pre-pr "$(mistake ignored '#1')"
branch feat/1
printf 'logs/\n' >.gitignore
run absorb '#1'
check 'an ignored log is reported' row $'^held\t.* ignored\t.*ignored by Git'
check 'the entry stays pending and is not written' [ "$(pending) $([ -e logs ] || echo absent)" = '1 absent' ]

printf '==> a read-only git directory\n'
new_repo
chmod a-w .git
run add mistakes pre-pr "$(mistake unwritable '#1')"
chmod u+w .git
check 'add never reports success when it cannot save' [ "$CODE $(grep -c '^saved' <<<"$OUT")" = '2 0' ]

printf '==> the worktree in work-dir.txt\n'
new_repo
run add mistakes pre-pr "$(mistake remote '#1')"
git worktree add -q -b feat/1 "$TMP_DIR/work-dir"
session_tmp="$(bash "$REPO_DIR/components/hooks/lib/session-paths.sh" session-tmp-dir)"
mkdir -p "$session_tmp"
printf '%s\n' "$TMP_DIR/work-dir" >"$session_tmp/work-dir.txt"
run absorb '#1'
check 'absorb works on the worktree of the session' [ "$(count remote "$TMP_DIR/work-dir/$MISTAKES")" = 1 ]
git worktree remove --force "$TMP_DIR/work-dir"
run add mistakes post-pr "$(mistake 'after cleanup' 'PR #2')"
check 'add still works after the worktree is removed' [ "$CODE" -eq 0 ]

cd "$TMP_DIR"
run add mistakes pre-pr "$(mistake outside '#1')"
check 'add outside a repository fails visibly' refused

if [ "$failures" -gt 0 ]; then
    printf '\n%s pending-log test(s) failed.\n' "$failures"
    exit 1
fi
printf '\nAll pending-log tests passed.\n'
