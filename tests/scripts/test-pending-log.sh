#!/usr/bin/env bash
# Tests for pending-log.sh with real repositories, worktrees and a real origin.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$REPO_DIR/components/scripts/pending-log.sh"
TMP_DIR="$(mktemp -d)"
TMP_DIR="$(cd "$TMP_DIR" && pwd -P)"
trap 'rm -rf "${TMP_DIR:?}"' EXIT
export GIT_CONFIG_GLOBAL="$TMP_DIR/gitconfig" CLAUDE_CODE_KIT_SESSION_ID=pending-log-test CLAUDE_CODE_KIT_TMP_ROOT="$TMP_DIR/kit-tmp"
# The tests act as an agent on the host, also when they run in a container worker.
unset CLAUDE_CODE_KIT_CONTAINER_WORKER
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
saved_id() { cut -f2 <<<"$OUT" | cut -d' ' -f1; }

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
check 'add prints the final heading and the issue_pr' row $'^saved\t2026-12-29-[0-9]{9} first\t#1$'
first_output=$OUT
run add mistakes pre-pr "$(mistake first '#1')"
check 'a repeated add prints the same heading and saves nothing' [ "$OUT $(pending)" = "$first_output 1" ]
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
for line in impact impact: 'impact:  '; do
    sed -i.bak "s/^impact: .*/$line/" "$(mistake 'no value' '#1')"
    run add mistakes pre-pr "$TMP_DIR/entry"
    check "a key without a value is refused: '$line'" refused
done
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

new_repo
git worktree add -q --detach "$TMP_DIR/same-event"
entry="$(mistake 'same event' '#1')"
pids=()
for i in 1 2 3 4 5 6 7 8 9 10 11 12; do
    (cd "$([ $((i % 2)) = 0 ] && echo "$REPO" || echo "$TMP_DIR/same-event")" \
        && bash "$SCRIPT" add mistakes pre-pr "$entry" >"$TMP_DIR/same-$i.out" 2>&1) &
    pids+=("$!")
done
parallel=ok
for pid in "${pids[@]}"; do wait "$pid" || parallel=failed; done
OUT="$(cat "$TMP_DIR"/same-*.out)"
check 'parallel adds of one event all succeed' [ "$parallel" = ok ]
check 'parallel adds of one event save it once and print the same heading' \
    [ "$(sort -u <<<"$OUT" | wc -l | tr -d ' ') $(pending)" = '1 1' ]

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
check 'only the entry reaches the log' not grep -q origin: "$MISTAKES"
commit_logs
first_output=$OUT
run absorb '#1'
check 'a second absorb changes nothing' [ -z "$(git status --porcelain)" ]
check 'a second absorb still lists every entry' [ "$OUT" = "$first_output" ]
check 'entries stay pending until they are in main' [ "$(pending)" = 3 ]

merge feat/1-a%b
branch feat/2
run absorb '#2'
check 'numbered entries in main are dropped, the others wait for their number' [ "$(pending)" = 1 ]
check 'entries in main are not added again' [ -z "$(git status --porcelain)$OUT" ]
# The work that saved the entry never got a PR.
find .git/claude-code-kit/pending-logs -name '*.md' -exec touch -t 2601010000 {} +
run absorb '#2'
check 'an entry in main does not wait for a number forever' [ "$CODE $(pending)" = '0 0' ]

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
check 'link sets the issue of a named entry' row $'^linked\t'"$planning"$' planning\t#1$'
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

printf '==> parallel works on one issue\n'
# saved_by <session> <arguments...>: the script as another session runs it.
saved_by() { local session=$1; shift; CLAUDE_CODE_KIT_SESSION_ID=$session run "$@"; }
# rows <type>: "<summary>|<issue_pr>" of the output lines of this type, without the IDs.
rows() { grep "^$1"$'\t' <<<"$OUT" | sed -E 's/^.*[0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]+ //' | sort | tr '\t\n' '|,'; }
new_repo
git worktree add -q -b feat/1-a "$TMP_DIR/work-a"
git worktree add -q -b feat/1-b "$TMP_DIR/work-b"
saved_by a add mistakes pre-pr "$(mistake 'a before its branch' '#1')"
saved_by b add mistakes pre-pr "$(mistake 'b before its branch' '#1')"
cd "$TMP_DIR/work-a"
saved_by a add mistakes pre-pr "$(mistake 'a on its branch' '#1')"
a_id="$(saved_id)"
cd "$TMP_DIR/work-b"
saved_by b absorb '#1'
check 'only entries that this work saved are this-work' [ "$(rows this-work)" = 'b before its branch|#1,' ]
check 'entries of a parallel work on the same issue are other-work' \
    [ "$(rows other-work)" = 'a before its branch|#1,a on its branch|#1,' ]
commit_logs

# B gets its PR first.
saved_by b link '#1 / PR #3'
check 'link completes only the own entry' [ "$(rows linked)" = 'b before its branch|#1 / PR #3,' ]
check 'link reports the entries of the other work' [ "$(grep -c '^unlinked' <<<"$OUT")" = 2 ]
saved_by b link '#1 / PR #3' "$a_id"
check 'an entry of another living branch is refused also by its ID' refused
saved_by b absorb '#1 / PR #3'
check 'the entries of the other work stay without a number' \
    [ "$(rows other-work)" = 'a before its branch|#1,a on its branch|#1,' ]
commit_logs

cd "$REPO"
git merge -q --squash feat/1-b >/dev/null
git commit -q -m b
git push -q origin main
git worktree remove "$TMP_DIR/work-b"
git branch -q -D feat/1-b
branch feat/9
run absorb '#9'
check 'entries in main wait for the number of their own work' [ "$(pending) $OUT" = '2 ' ]

cd "$TMP_DIR/work-a"
saved_by a link '#1 / PR #2'
check 'link completes the own entries that another branch took and merged' \
    [ "$(rows linked)" = 'a before its branch|#1 / PR #2,a on its branch|#1 / PR #2,' ]
cd "$REPO"
run absorb '#9'
check 'every entry ends with the PR of its own work' \
    [ "$(sed -nE -e 's/^### [0-9-]+ (. .* branch)$/\1/p' -e 's/^issue_pr: (#1.*)/\1/p' "$MISTAKES" \
        | paste -d'|' - - | sort | tr '\n' ,)" \
    = 'a before its branch|#1 / PR #2,a on its branch|#1 / PR #2,b before its branch|#1 / PR #3,' ]
commit_logs
merge feat/9
branch feat/10
run absorb '#10'
check 'entries with their numbers in main are dropped' [ "$(pending)" = 0 ]

printf '==> entries that the parent of a container worker saved\n'
new_repo
saved_by parent add mistakes pre-pr "$(mistake 'by the parent' none)"
parent_id="$(saved_id)"
saved_by parent link '#1' "$parent_id"
saved_by stranger add mistakes pre-pr "$(mistake 'by a stranger' '#1')"
stranger_id="$(saved_id)"
branch feat/1
# worker <arguments...>: the script as a container worker runs it, without the session of its parent.
worker() { CLAUDE_CODE_KIT_CONTAINER_WORKER=1 saved_by container-worker "$@"; }
worker link '#1' "$parent_id"
worker absorb '#1'
check 'a handed-over entry is this-work' [ "$(rows this-work)" = 'by the parent|#1,' ]
check 'an entry that was not handed over is other-work' [ "$(rows other-work)" = 'by a stranger|#1,' ]
worker add mistakes pre-pr "$(mistake 'by the worker' '#1')"
saved_by resumed-parent link '#1 / PR #2'
check 'the parent completes both, also from a new session' \
    [ "$(rows linked)" = 'by the parent|#1 / PR #2,by the worker|#1 / PR #2,' ]
saved_by stranger link '#1 / PR #3' "$stranger_id"
check 'a number can still be completed by ID' [ "$(rows linked)" = 'by a stranger|#1 / PR #3,' ]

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

printf '==> a log that differs from the pending entry\n'
# Each case: saved issue_pr, edit of the log in the branch, expected reason.
while IFS='|' read -r saved_as edit reason; do
    new_repo
    run add mistakes pre-pr "$(mistake edited "$saved_as")"
    branch feat/1
    run absorb "$saved_as"
    sed -i.bak "$edit" "$MISTAKES" && rm "$MISTAKES.bak"
    commit_logs
    run absorb "$saved_as"
    check "the difference is reported in the branch: $edit" row $'^held\t.* edited\t.*'"$reason"
    check 'the entry in the branch is still listed' row $'^(this|other)-work\tadded\t'
    check 'the edited log is not overwritten' [ -z "$(git status --porcelain)" ]
    merge feat/1
    branch feat/2
    run absorb '#2'
    check 'an entry that differs from main stays pending' [ "$(pending)" = 1 ]
    check 'the difference from main is reported' row $'^held\t.* edited\t.*'"$reason"
    check 'the log in main is not overwritten' [ -z "$(git status --porcelain)" ]
    run add mistakes pre-pr "$(mistake edited "$saved_as")"
    check 'the pending entry keeps its origin' row $'\t'"$saved_as\$"
done <<'CASES'
#1 / PR #2|s/^issue_pr: #1 .*/issue_pr: #1 \/ PR #3/|issue_pr
PR #2|s/^issue_pr: PR #2/issue_pr: #1/|issue_pr
#1 / PR #2|s/^\(### [0-9-]*\) edited/\1 reworded/|heading
CASES

new_repo
run add mistakes pre-pr "$(mistake completed '#1')"
completed="$(saved_id)"
branch feat/1
run absorb '#1'
sed -i.bak 's/^issue_pr: #1$/issue_pr: #1 \/ PR #2/' "$MISTAKES" && rm "$MISTAKES.bak"
commit_logs
merge feat/1
branch feat/2
run absorb '#2'
check 'a number that only the log has does not drop the entry' [ "$(pending)" = 1 ]
run link '#1 / PR #2' "$completed"
run absorb '#2'
check 'the entry is dropped once both have the same number' [ "$(pending)" = 0 ]

printf '==> logs that cannot take entries\n'
new_repo
run add mistakes pre-pr "$(mistake ignored '#1')"
branch feat/1
printf 'logs/\n' >.gitignore
run absorb '#1'
check 'an ignored log is reported' row $'^held\t.* ignored\t.*ignored by Git'
check 'the entry stays pending and is not written' [ "$(pending) $([ -e logs ] || echo absent)" = '1 absent' ]

printf 'untouched\n' >"$TMP_DIR/outside"
for link in logs "$MISTAKES"; do
    new_repo
    run add mistakes pre-pr "$(mistake linked '#1')"
    branch feat/1
    [ "$link" = logs ] || mkdir logs
    target="$TMP_DIR/outside"
    if [ "$link" = logs ]; then target="$TMP_DIR/outside-dir"; mkdir "$target"; fi
    ln -s "$target" "$link"
    run absorb '#1'
    check "a symbolic link is reported: $link" row $'^held\t.* linked\t.*symbolic link'
    check 'nothing is written through the link' \
        [ "$(cat "$TMP_DIR/outside") $(ls "$TMP_DIR/outside-dir") $(pending)" = 'untouched  1' ]
done
new_repo
run add mistakes pre-pr "$(mistake planted '#1')"
branch feat/1
mkdir logs
ln -s "$TMP_DIR/outside" "$MISTAKES.pending-log-tmp"
run absorb '#1'
check 'a planted link at a guessable temporary path is not followed' \
    [ "$(cat "$TMP_DIR/outside") $(count planted)" = 'untouched 1' ]
check 'the new log has the usual permissions' [ -n "$(find "$MISTAKES" -perm "$(printf '%o' $((0666 & ~$(umask))))")" ]
chmod 664 "$MISTAKES"
run add mistakes pre-pr "$(mistake 'second planted' '#1')"
run absorb '#1'
check 'an existing log keeps its permissions' [ -n "$(find "$MISTAKES" -perm 664)" ]
check 'no temporary file is left' [ "$(find logs -type f | wc -l | tr -d ' ')" = 1 ]

printf '==> address\n'
# new_log_repo: a work branch whose logs have the entries of the following variables.
FIRST=2026-12-29-000000001 SECOND=2026-12-29-000000002 BOTH=2026-12-29-01
numbered() { sed "1s/^### /### $1 /" "$(mistake "$2" '#1')"; printf '\n'; }
new_log_repo() {
    new_repo
    mkdir logs
    {
        cat "$REPO_DIR/components/templates/log_ai_mistakes.md"
        printf '\n'
        numbered "$FIRST" first
        numbered "$SECOND" second
        numbered "$BOTH" 'old mistake'
    } >"$MISTAKES"
    {
        cat "$REPO_DIR/components/templates/log_workflow_stops.md"
        printf '\n### %s old stop\nstatus: open\n' "$BOTH"
    } >"$STOPS"
    commit_logs
    git push -q origin main
    branch feat/5
}
changed_lines() { git diff -U0 | grep -E '^[-+][^-+]' | tr '\n' ,; }
new_log_repo
run address '#5' "$FIRST" 2026-12-29-999999999
check 'an unknown ID is refused' refused
check 'a refused address changes nothing' [ -z "$(git status --porcelain)" ]
run address '#5' "$BOTH"
check 'an ID that both logs have is refused without its kind' refused
run address '#5' "$FIRST"
check 'address reports the new status' row $'^addressed\t'"$FIRST"$' first\taddressed\\(#5\\)$'
check 'address changes only the status line' [ "$(changed_lines)" = '-status: open,+status: addressed(#5),' ]
check 'address changes the named entry' \
    [ "$(awk -v id="$FIRST" '$1 == "###" { on = ($2 == id) } on && /^status:/' "$MISTAKES")" = 'status: addressed(#5)' ]
run address '#6' "$FIRST"
check 'an addressed entry keeps its issue' \
    [ "$CODE $OUT $(changed_lines)" = $'0 unchanged\t'"$FIRST"$' first\taddressed(#5) -status: open,+status: addressed(#5),' ]
git checkout -q -- logs
run address '#5' "stops-$BOTH"
check 'the kind selects the log' [ "$(git diff --name-only) $(changed_lines)" = "$STOPS -status: open,+status: addressed(#5)," ]
git checkout -q -- logs
git switch -q main
run address '#5' "$FIRST"
check 'address is refused on main' refused
git switch -q feat/5
for arguments in "address 5 $FIRST" 'address #5' 'address #5 first'; do
    # shellcheck disable=SC2086 # the words are separate arguments
    run $arguments
    check "address is refused: $arguments" refused
done

printf '==> check\n'
# A fake gh: issue bodies are files; a missing file is a failed request.
mkdir "$TMP_DIR/bin" "$TMP_DIR/bodies"
cat >"$TMP_DIR/bin/gh" <<GH
#!/usr/bin/env bash
[ "\$1 \$2 \$4 \$5 \$6 \$7 \$8 \$9" = 'issue view --repo owner/repo --json body --jq .body' ] || exit 1
cat "$TMP_DIR/bodies/\$3"
GH
chmod +x "$TMP_DIR/bin/gh"
body() { cat >"$TMP_DIR/bodies/$1"; }
run_check() { PATH="$TMP_DIR/bin:$PATH" run check owner/repo "$@"; }
body 5 <<BODY
## Overview
See $BOTH.

## Log Entries to Address
- \`$FIRST\`
- \`$SECOND\`

## Done Criteria
- other text
BODY
run_check '#5'
check 'open entries stop with their own exit code' [ "$CODE" -eq 1 ]
check 'every open entry is listed with its issue' \
    [ "$OUT" = $'open\t'"$FIRST"$' first\t#5\nopen\t'"$SECOND"$' second\t#5' ]
run address '#5' "$FIRST"
commit_logs
run address '#5' "$SECOND"
run_check '#5'
check 'an update without a commit does not count' [ "$CODE $OUT" = $'1 open\t'"$SECOND"$' second\t#5' ]
commit_logs
run_check '#5'
check 'the check passes once all are updated' [ "$CODE $OUT" = '0 ' ]

printf '## Overview\nFixes %s\n\n- an item\n' "$BOTH" | body 6
run_check '#6'
check 'an issue without the section passes' [ "$CODE $OUT" = '0 ' ]
# shellcheck disable=SC2016 # literal Markdown
printf '````text\n```\n## Log Entries to Address\n- `%s`\n````\n' "$BOTH" | body 7
run_check '#7'
check 'the section in a code block is an example' [ "$CODE $OUT" = '0 ' ]
# shellcheck disable=SC2016 # literal Markdown
printf '```\ncode\n```\r\n### Log entries to address (optional)\r\n- `stops-%s`\r\n' "$BOTH" | body 8
run_check '#6' '#8'
check 'every named issue is checked, also with CRLF and another heading level' [ "$CODE $OUT" = $'1 open\t'"$BOTH"$' old stop\t#8' ]
printf '## Log Entries to Address\n- none\n' | body 9
run_check '#9'
check 'a section that says none passes' [ "$CODE $OUT" = '0 ' ]
while IFS='|' read -r text description; do
    printf '## Log Entries to Address\n%b\n\n## Scope\n- x\n' "$text" | body 10
    run_check '#10'
    check "the check fails for $description" refused
done <<'CASES'
|a section without an entry
- [entry ID]|a placeholder
- `2026-12-29-999999999`|an unknown ID
- `2026-12-29-01`|an ID that both logs have
CASES
run_check '#404'
check 'an issue that cannot be read stops the check' refused

run add mistakes pre-pr "$(mistake elsewhere '#1')"
elsewhere="$(saved_id)"
git switch -q -c feat/other
run absorb '#1'
git stash -q -u && git switch -q feat/5
printf '## Log Entries to Address\n- %s\n' "$elsewhere" | body 11
run_check '#11'
check 'an entry of another branch stops the check and names the branch' refused
check 'the message names the branch' has 'claimed by the branch feat/other'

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
