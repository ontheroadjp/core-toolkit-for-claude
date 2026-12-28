#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="${REPO_DIR}/components/scripts/merge-pr.sh"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

failures=0
pass() { printf 'PASS: %s\n' "$1"; }
fail() { printf 'FAIL: %s\n' "$1"; failures=$((failures + 1)); }

mkdir -p "${TMP_DIR}/bin"
# Fake gh. checks.<n> is the n-th `pr checks` answer (the last one repeats); a file that
# starts with "error:" is printed to stderr with exit 1.
cat > "${TMP_DIR}/bin/gh" <<'GH'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "$FAKE/calls"
case "$1 $2" in
    'api --hostname')
        case "$4" in
            repos/acme/widgets/actions/runs\?event=pull_request*)
                jq -n --arg head "$FAKE_HEAD" '{id:12,created_at:"2026-01-01T01:00:00Z",event:"pull_request",path:".github/workflows/t.yml",head_sha:$head,pull_requests:[{number:7}],run_attempt:1}' | jq "$(cat "$FAKE/run" 2>/dev/null || echo .)" |
                    jq '[{workflow_runs: (if type=="array" then . else [.] end)}]' ;;
            repos/acme/widgets/actions/runs/12/attempts/*/jobs*)
                jq -n --arg head "$FAKE_HEAD" '[{jobs:[{run_attempt:1,name:"ci-gate",id:34,status:"completed",conclusion:"success",head_sha:$head}]}]' ;;
            *) exit 1 ;;
        esac ;;
    'pr checks')
        n=$(($(cat "$FAKE/polls") + 1)); echo "$n" > "$FAKE/polls"
        while [ ! -f "$FAKE/checks.$n" ]; do n=$((n - 1)); done
        if grep -q '^error:' "$FAKE/checks.$n"; then cat "$FAKE/checks.$n" >&2; exit 1; fi
        cat "$FAKE/checks.$n" ;;
    'pr view')
        case "$*" in
            # confirm_failures: how many reads after the merge still fail.
            *mergeCommit*)
                left=$(cat "$FAKE/confirm_failures" 2>/dev/null || echo 0)
                if [ "$left" -gt 0 ]; then echo $((left - 1)) > "$FAKE/confirm_failures"; exit 1; fi
                jq -r 'select(.state == "MERGED") | .mergeCommit.oid' "$FAKE/view" ;;
            *) cat "$FAKE/view" ;;
        esac ;;
    'pr merge')
        if [ -f "$FAKE/merge_error" ]; then cat "$FAKE/merge_error" >&2; exit 1; fi
        oid=$FAKE_HEAD
        # squash: a new commit on main, so the branch itself stays unmerged for git.
        # merge: a real 2-parent merge commit on main, keeping the branch commit SHA reachable.
        if [ -f "$FAKE/squash" ]; then
            oid=$(git -C "$FAKE_WORK" commit-tree -p origin/main -m squash "$FAKE_HEAD^{tree}")
        elif [[ "$*" == *" --merge "* ]]; then
            oid=$(git -C "$FAKE_WORK" commit-tree -p origin/main -p "$FAKE_HEAD" -m "Merge pull request #7" "$FAKE_HEAD^{tree}")
        fi
        git -C "$FAKE_WORK" push -q origin "$oid:main"
        jq --arg oid "$oid" '.state = "MERGED" | .mergeCommit = {oid: $oid}' "$FAKE/view" > "$FAKE/view.new"
        mv "$FAKE/view.new" "$FAKE/view"
        [ ! -f "$FAKE/merge_reply_lost" ] || exit 1 ;;
    *) exit 1 ;;
esac
GH
chmod +x "${TMP_DIR}/bin/gh"
export PATH="${TMP_DIR}/bin:${PATH}"

PR=https://github.com/acme/widgets/pull/7
PASSED='[{"name":"ci-gate","link":"https://github.com/acme/widgets/actions/runs/12/job/34","event":"pull_request","state":"SUCCESS"}]'
RUNNING=${PASSED/SUCCESS/IN_PROGRESS}
FAILED=${PASSED/SUCCESS/FAILURE}
CANCELLED=${PASSED/SUCCESS/CANCELLED}
SKIPPED=${PASSED/SUCCESS/SKIPPED}
MIXED=$(jq -c '. + [{name:"other",state:"FAILURE"}]' <<<"$PASSED")
NONE="error: no checks reported on the 'patch/x' branch"

case_number=0
# setup <with|without workflows> [work dir name]: each case gets its own directories.
setup() {
    case_number=$((case_number + 1))
    local root="${TMP_DIR}/case-${case_number}"
    export FAKE="${root}/fake" FAKE_WORK="${root}/${2:-repo}"
    mkdir -p "$FAKE" "$FAKE_WORK"
    git init -q --bare -b main "${root}/origin"
    git init -q -b main "$FAKE_WORK"
    cd "$FAKE_WORK"
    git config user.email test-fixture.invalid
    git config user.name t
    git remote add origin "${root}/origin"
    printf 'a\n' > a.txt
    if [ "$1" = with ]; then mkdir -p .github/workflows; cp "$REPO_DIR/components/templates/ci-gate.yml" .github/workflows/t.yml; fi
    git add -A; git commit -q -m init; git push -q origin main
    git checkout -q -b patch/x
    printf 'b\n' > a.txt; git commit -q -am change
    FAKE_HEAD="$(git rev-parse HEAD)"; export FAKE_HEAD
    git push -q -u origin patch/x
    # Newer Git creates origin/HEAD on fetch; create it here so every Git version sees the same refs.
    git remote set-head origin main >/dev/null
    echo 0 > "$FAKE/polls"
    view '.'
    : > "$FAKE/calls"
}
view() {
    jq -n --arg head "$FAKE_HEAD" '{state:"OPEN",isDraft:false,isCrossRepository:false,baseRefName:"main",headRefOid:$head,mergeable:"MERGEABLE",headRefName:"patch/x"}' | jq "$1" > "$FAKE/view"
}
checks() { local n=1 c; for c in "$@"; do printf '%s\n' "$c" > "$FAKE/checks.$n"; n=$((n + 1)); done; }
run() { RC=0; OUT="$(bash "$SCRIPT" --pr "$PR" --head "$FAKE_HEAD" --poll-seconds 0 --register-seconds 0 --wait-seconds 5 "$@" 2>&1)" || RC=$?; }
expect() { # <rc> <output line prefix> <merge called: yes|no> <description>
    local merged=no
    if grep -q '^pr merge' "$FAKE/calls"; then merged=yes; fi
    if [ "$RC" -eq "$1" ] && grep -q "^$2" <<<"$OUT" && [ "$merged" = "$3" ]; then pass "$4"; else fail "$4 (rc=$RC merge=$merged: ${OUT//$'\n'/ })"; fi
}

setup with; checks "$PASSED"; run
expect 0 'local_main=synced' yes 'passing CI merges and syncs main'
if [ "$(git rev-parse main)" = "$FAKE_HEAD" ] && [ "$(git branch --show-current)" = main ]; then pass 'local main holds the merge'; else fail 'local main holds the merge'; fi
if grep -qx "pr merge $PR --squash --match-head-commit $FAKE_HEAD" "$FAKE/calls"; then pass 'squash merge is pinned to the head SHA'; else fail 'squash merge is pinned to the head SHA'; fi
run; expect 0 'status=merged' yes 'a rerun after the merge reports merged'
if [ "$(grep -c '^pr merge' "$FAKE/calls")" -eq 1 ]; then pass 'a rerun does not merge twice'; else fail 'a rerun does not merge twice'; fi

setup with; checks "$RUNNING" "$RUNNING" "$PASSED"; run
expect 0 'status=merged' yes 'pending CI is awaited'
setup with; checks "$PASSED" "$FAILED"; run
expect 3 'reason=failed checks: ci-gate' no 'a changed gate is not missed'
setup with; checks "$FAILED"; run
expect 3 'status=ci_failed' no 'failed CI blocks the merge'
setup with; checks "$CANCELLED"; run
expect 3 'status=ci_failed' no 'cancelled CI blocks the merge'
setup with; checks "$RUNNING"; run --wait-seconds 0
expect 5 'status=pending' no 'unfinished CI blocks the merge'
setup with; checks "$MIXED"; run
expect 0 'ci=passed (ci-gate)' yes 'only the gate determines the CI verdict'
setup with; checks "$SKIPPED"; run
expect 3 'status=ci_failed' no 'skipped gate blocks merge'
setup with; checks "$NONE"; run
expect 4 'reason=ci-gate was not reported' no 'missing gate blocks merge'
setup with; checks 'error: HTTP 401'; run
expect 4 'status=stopped' no 'unreadable checks block merge'
setup without; checks "$PASSED"; run
expect 4 'reason=missing ci-gate workflow' no 'no workflow blocks even a successful check'
setup without; mkdir -p .github/workflows
cp "$REPO_DIR/components/templates/ci-gate.yml" .github/workflows/t.yml
git add .github; git commit -qm gate; git push -q origin patch/x
FAKE_HEAD=$(git rev-parse HEAD); view '.'; checks "$PASSED"; run
expect 0 'status=merged' yes 'the PR introducing the workflow can merge'
for invalid in "${PASSED/pull_request/push}" "${PASSED/github.com/other.com}" "${PASSED/34/35}" "$(jq '. + .' <<<"$PASSED")" "${PASSED/ci-gate/unit}"; do
    setup with; checks "$invalid"; run
    expect 4 'status=stopped' no 'reject ambiguous, unrelated or stale check'
done
for filter in '.head_sha="other"' '.path="other"' '.pull_requests=[]' '.event="push"'; do
    setup with; echo "$filter" > "$FAKE/run"; checks "$PASSED"; run
    expect 4 'status=stopped' no "reject wrong run: $filter"
done

setup with; checks "$PASSED"
echo '[., (.id=13 | .created_at="2026-01-02T01:00:00Z")]' > "$FAKE/run"
run
expect 4 'reason=cannot verify latest ci-gate run' no 'reopened PR rejects old success while new run has no gate'
setup with; checks "$PASSED"; echo '.run_attempt=2' > "$FAKE/run"; run
expect 4 'reason=cannot verify current ci-gate job' no 'previous attempt cannot satisfy the rerun'

while IFS='|' read -r filter reason; do
    setup with; checks "$PASSED"; view "$filter"; run
    expect 4 "reason=$reason" no "not merged: $reason"
done <<'CASES'
.headRefOid = "0"|PR head moved
.isDraft = true|PR is a draft
.isCrossRepository = true|PR comes from a fork
.baseRefName = "dev"|PR base is not main
.state = "CLOSED"|PR is CLOSED
.mergeable = "CONFLICTING"|PR conflicts with main
CASES
setup with; checks "$PASSED"; view '.mergeable = "UNKNOWN"'; run --wait-seconds 0
expect 5 'status=pending' no 'unknown mergeability is not mergeable'
setup with; checks "$PASSED"; printf 'blocked by rules\n' > "$FAKE/merge_error"; run
expect 4 'reason=merge not confirmed: blocked by rules' yes 'a refused merge is reported as stopped'

if grep -qx 'status=unconfirmed' <<<"$OUT"; then fail 'a refused merge is not unconfirmed'; else pass 'a refused merge is not unconfirmed'; fi

# Issue #609: a read failure after the merge must never look like "not merged".
setup with; checks "$PASSED"; echo 2 > "$FAKE/confirm_failures"; run
expect 0 'status=merged' yes 'a temporary read failure after the merge is retried'
setup with; checks "$PASSED"; echo 2 > "$FAKE/confirm_failures"; : > "$FAKE/merge_reply_lost"; run
expect 0 'status=merged' yes 'a lost merge reply is resolved by the PR state'
setup with; checks "$PASSED"; echo 99 > "$FAKE/confirm_failures"; run
expect 6 'status=unconfirmed' yes 'an unreadable result is unconfirmed, not stopped'
echo 0 > "$FAKE/confirm_failures"; run
expect 0 'status=merged' yes 'a rerun settles an unconfirmed merge'
setup with; checks "$PASSED"; view '.state = "MERGED"'; echo 99 > "$FAKE/confirm_failures"; run
expect 6 'status=unconfirmed' no 'an already merged PR is never reported as stopped'

setup with; checks "$PASSED"
git checkout -q main; printf 'local\n' > local.txt; git add -A; git commit -q -m diverged; git checkout -q patch/x
run; expect 0 'local_main=unsynced' yes 'a failed sync keeps the merged status'

# Ignored local file at a path origin/main starts to track must survive sync_main without being overwritten.
setup with; checks "$PASSED"
git checkout -q main
printf 'local-ignored.env\n' > .gitignore
git add .gitignore; git commit -q -m 'add gitignore'; git push -q origin main
main_before="$(git rev-parse main)"
git checkout -q patch/x
git merge -q --no-edit main
printf 'tracked-from-pr\n' > local-ignored.env
git add -f local-ignored.env; git commit -q -m 'track ignored path'
git push -q origin patch/x
FAKE_HEAD="$(git rev-parse HEAD)"; view '.'
git checkout -q main
printf 'keep-my-ignored-env\n' > local-ignored.env
run
expect 0 'local_main=unsynced' yes 'sync_main refuses to overwrite colliding ignored file'
if [ "$(git rev-parse main)" = "$main_before" ] && [ "$(cat local-ignored.env)" = 'keep-my-ignored-env' ]; then
    pass 'colliding ignored file and main HEAD survive sync_main'
else
    fail 'colliding ignored file or main HEAD was altered during sync_main'
fi

setup with .claude/worktrees/wt; checks "$PASSED"; run
expect 0 'local_main=fetched' yes 'a worktree only fetches'
if [ "$(git branch --show-current)" != main ]; then pass 'a worktree never checks out main'; else fail 'a worktree never checks out main'; fi

# Issue #668: linked worktree auto-syncs the main repository when it is on main and clean,
# and resolves the target worktree from ${SESSION_TMP_DIR}/work-dir.txt when present.
setup_linked() {
    setup with
    local main_dir="$FAKE_WORK"
    local wt_dir="${main_dir}-worktree-1"
    git -C "$main_dir" checkout -q main
    git -C "$main_dir" worktree add -q "$wt_dir" patch/x
    LINKED_MAIN="$main_dir"
    LINKED_WT="$wt_dir"
    FAKE_WORK="$wt_dir"
    cd "$wt_dir"
}

setup_linked; checks "$PASSED"; run
expect 0 'local_main=synced' yes 'linked worktree fast-forwards clean main repository on main'
if [ "$(git -C "$LINKED_MAIN" rev-parse main)" = "$FAKE_HEAD" ] && [ "$(git -C "$LINKED_MAIN" branch --show-current)" = main ]; then
    pass 'main repository HEAD advanced to the merged commit'
else
    fail 'main repository HEAD advanced to the merged commit'
fi

# Ignored local file in linked main repository at a path origin/main starts to track must survive.
setup_linked; checks "$PASSED"
printf 'local-ignored.env\n' > "$LINKED_MAIN/.gitignore"
git -C "$LINKED_MAIN" add .gitignore
git -C "$LINKED_MAIN" commit -q -m 'add gitignore'
git -C "$LINKED_MAIN" push -q origin main
main_before="$(git -C "$LINKED_MAIN" rev-parse main)"
git -C "$LINKED_WT" merge -q --no-edit main
printf 'tracked-from-pr\n' > "$LINKED_WT/local-ignored.env"
git -C "$LINKED_WT" add -f local-ignored.env
git -C "$LINKED_WT" commit -q -m 'track ignored path'
git -C "$LINKED_WT" push -q origin patch/x
FAKE_HEAD="$(git -C "$LINKED_WT" rev-parse HEAD)"; view '.'
printf 'keep-my-ignored-env\n' > "$LINKED_MAIN/local-ignored.env"
run
expect 0 'local_main=fetched' yes 'linked main sync refuses to overwrite colliding ignored file'
if [ "$(git -C "$LINKED_MAIN" rev-parse main)" = "$main_before" ] \
    && [ "$(cat "$LINKED_MAIN/local-ignored.env")" = 'keep-my-ignored-env' ]; then
    pass 'colliding ignored file and main HEAD survive linked main repo sync'
else
    fail 'colliding ignored file or main HEAD was altered during linked main repo sync'
fi

setup_linked; checks "$PASSED"
printf 'dirty\n' > "$LINKED_MAIN/untracked.txt"
main_before="$(git -C "$LINKED_MAIN" rev-parse main)"
run
expect 0 'local_main=fetched' yes 'linked worktree keeps local_main=fetched when main repository is dirty'
if [ "$(git -C "$LINKED_MAIN" rev-parse main)" = "$main_before" ]; then
    pass 'dirty main repository is not modified'
else
    fail 'dirty main repository is not modified'
fi

setup_linked; checks "$PASSED"
git -C "$LINKED_MAIN" checkout -q -b other-branch
main_before="$(git -C "$LINKED_MAIN" rev-parse main)"
run
expect 0 'local_main=fetched' yes 'linked worktree keeps local_main=fetched when main repository is not on main'
if [ "$(git -C "$LINKED_MAIN" rev-parse main)" = "$main_before" ] && [ "$(git -C "$LINKED_MAIN" branch --show-current)" = other-branch ]; then
    pass 'non-main branch in main repository is not switched'
else
    fail 'non-main branch in main repository is not switched'
fi

setup_linked; checks "$PASSED"
printf 'local\n' > "$LINKED_MAIN/local.txt"
git -C "$LINKED_MAIN" add local.txt
git -C "$LINKED_MAIN" commit -q -m diverged
main_before="$(git -C "$LINKED_MAIN" rev-parse main)"
run
expect 0 'local_main=fetched' yes 'linked worktree keeps local_main=fetched when main repository diverged'
if [ "$(git -C "$LINKED_MAIN" rev-parse main)" = "$main_before" ]; then
    pass 'diverged main repository is not forced'
else
    fail 'diverged main repository is not forced'
fi

# work-dir.txt: run merge-pr.sh from the main repository targeting the linked worktree.
setup_linked; checks "$PASSED"
cd "$LINKED_MAIN"
export CLAUDE_CODE_KIT_SESSION_ID=merge-pr-workdir-sid
export CLAUDE_CODE_KIT_TMP_ROOT="${TMP_DIR}/merge-pr-tmp"
merge_tmp="$(bash "${REPO_DIR}/components/hooks/lib/session-paths.sh" session-tmp-dir)"
mkdir -p "$merge_tmp"
printf '%s\n' "$LINKED_WT" > "${merge_tmp}/work-dir.txt"
run
expect 0 'local_main=synced' yes 'work-dir.txt lets merge-pr.sh run from main repo against linked worktree'
if [ "$(git -C "$LINKED_MAIN" rev-parse main)" = "$FAKE_HEAD" ]; then
    pass 'work-dir.txt run fast-forwards main repository'
else
    fail 'work-dir.txt run fast-forwards main repository'
fi

: > "${merge_tmp}/work-dir.txt"
: > "$FAKE/calls"
run
expect 2 'merge-pr.sh: work-dir.txt must contain a single directory path' no 'empty work-dir.txt exits 2'
rm -f "${merge_tmp}/work-dir.txt"
unset CLAUDE_CODE_KIT_SESSION_ID CLAUDE_CODE_KIT_TMP_ROOT

# Issue #600: the merged branch is deleted without force; a cleanup problem never changes the merge result.
refs() { # <expected refs besides main, space separated> <description>
    local left
    left="$(cd "$FAKE_WORK" && { git for-each-ref --format='%(refname)' refs/heads refs/remotes; git ls-remote --heads origin | sed 's/.*refs/remote:refs/'; } | grep -v '/main$' | grep -vx 'refs/remotes/origin/HEAD' | paste -sd' ' -)" || true
    if [ "$left" = "$1" ]; then pass "$2"; else fail "$2 (left: $left)"; fi
}
ALL='refs/heads/patch/x refs/remotes/origin/patch/x remote:refs/heads/patch/x'
squash() { : > "$FAKE/squash"; }
setup with; checks "$PASSED"; squash; run
expect 0 'branch_cleanup=deleted' yes 'the branch is deleted after a squash merge'
refs '' 'local, remote and tracking branches are gone'
if git show-ref -q --verify refs/heads/main && git ls-remote --exit-code --heads origin main >/dev/null; then pass 'main is kept'; else fail 'main is kept'; fi
run; expect 0 'branch_cleanup=deleted' yes 'a rerun after the cleanup succeeds'

setup with; checks "$PASSED"; squash; git branch -q other; git push -q origin other; run
refs 'refs/heads/other refs/remotes/origin/other remote:refs/heads/other' 'unrelated branches at the same commit are kept'

setup with; checks "$PASSED"; squash; git commit -q --allow-empty -m unpushed; run
expect 0 'branch_cleanup=kept: refs/heads/patch/x is not' yes 'an unpushed commit keeps the merged status'
refs "$ALL" 'an unpushed commit keeps every branch'

setup with; checks "$PASSED"; squash
git push -q origin "$(git commit-tree -p HEAD -m other 'HEAD^{tree}'):refs/heads/patch/x"; run
expect 0 'branch_cleanup=kept: refs/remotes/origin/patch/x is not' yes 'a moved remote branch keeps the merged status'
refs "$ALL" 'a moved remote branch keeps every branch'

setup with; checks "$PASSED"; squash; git branch -q --unset-upstream; run
expect 0 'branch_cleanup=kept: git branch -d refused' yes 'a branch without an upstream keeps the merged status'
refs "$ALL" 'a branch without an upstream is never forced'

setup with; checks "$PASSED"; squash; git checkout -q main; git worktree add -q ../wt patch/x; run
expect 0 'branch_cleanup=kept: git branch -d refused' yes 'use by another worktree keeps the merged status'
refs "$ALL" 'a branch used by another worktree is kept'

# Issue #688: a linked worktree releases the merged branch, so branch and worktree can both go without force.
on_branch() { # <expected branch, empty when detached> <description>
    local current
    current="$(git -C "$LINKED_WT" branch --show-current)"
    if [ "$current" = "$1" ]; then pass "$2"; else fail "$2 (on: ${current:-detached})"; fi
}
setup with; checks "$PASSED"; squash
LINKED_MAIN="$FAKE_WORK"; LINKED_WT="${FAKE_WORK}-worktree-1"
git checkout -q main
# Same steps as /work-multi: detached worktree, then the worker's branch, then /git-pr's push.
git worktree add -q --detach "$LINKED_WT" origin/main
cd "$LINKED_WT"; FAKE_WORK="$LINKED_WT"
git checkout -q -b patch/y; printf 'c\n' > a.txt; git commit -q -am change
git push -q -u origin HEAD:refs/heads/patch/y
FAKE_HEAD="$(git rev-parse HEAD)"; view '.headRefName = "patch/y"'
run; expect 0 'branch_cleanup=deleted' yes 'a linked worktree merge deletes the branch'
refs "$ALL" 'only the unrelated branch is left: no merged branch, no worktree-<N>'
if [ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ]; then pass 'the worktree is left at the merged origin/main'; else fail 'the worktree is left at the merged origin/main'; fi
run; expect 0 'branch_cleanup=deleted' yes 'a rerun in the released worktree succeeds'
printf 'x\n' > untracked.txt
if git -C "$LINKED_MAIN" worktree remove "$LINKED_WT" 2>/dev/null; then fail 'a dirty worktree is not removed'; else pass 'a dirty worktree is not removed'; fi
rm -f untracked.txt; cd "$LINKED_MAIN"
if git worktree remove "$LINKED_WT" && [ ! -e "$LINKED_WT" ]; then pass 'the clean worktree is removed without force'; else fail 'the clean worktree is removed without force'; fi

setup_linked; checks "$PASSED"; squash; ln -s "$LINKED_MAIN" .claude; run
expect 0 'branch_cleanup=deleted' yes 'untracked toolkit links do not block the cleanup'

setup_linked; checks "$PASSED"; squash; printf 'wip\n' > a.txt; run
expect 0 'branch_cleanup=kept: the worktree has uncommitted changes' yes 'uncommitted changes keep the merged status'
refs "$ALL" 'uncommitted changes keep every branch'
on_branch patch/x 'uncommitted changes keep the branch checked out'
if [ "$(cat a.txt)" = wip ]; then pass 'uncommitted changes survive'; else fail 'uncommitted changes survive'; fi

setup_linked; checks "$PASSED"; squash; git commit -q --allow-empty -m unpushed; run
expect 0 'branch_cleanup=kept: refs/heads/patch/x is not' yes 'an unpushed commit in a linked worktree is kept'
refs "$ALL" 'an unpushed commit in a linked worktree keeps every branch'
on_branch patch/x 'an unpushed commit keeps the branch checked out'

setup_linked; checks "$PASSED"; squash; git branch -q --unset-upstream; run
expect 0 'branch_cleanup=kept: git branch -d refused' yes 'a linked worktree branch without an upstream is kept'
refs "$ALL" 'a linked worktree branch without an upstream is never forced'

setup with; checks "$PASSED"; squash; git -C ../origin config receive.denyDeletes true; run
expect 0 'branch_cleanup=kept: local branch deleted' yes 'a refused remote deletion keeps the merged status'
refs 'refs/remotes/origin/patch/x remote:refs/heads/patch/x' 'a refused remote deletion leaves the remote branch'

# Conditional remote deletion: another clone moves the remote branch between check and delete -> branch survives.
setup with; checks "$PASSED"; squash
cat > "$FAKE/move-before-delete.sh" <<'HOOK'
#!/usr/bin/env bash
set -euo pipefail
if [ -f "$FAKE/trigger_move" ] && ! env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE git -C "$FAKE_WORK" show-ref --quiet --verify refs/heads/patch/x; then
    rm -f "$FAKE/trigger_move"
    other="$(mktemp -d)"
    env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE bash -euo pipefail -c '
        git clone -q "$1" "$2"
        git -C "$2" config user.email test-fixture.invalid
        git -C "$2" config user.name t
        git -C "$2" checkout -q patch/x
        printf "concurrent\n" > "$2/concurrent.txt"
        git -C "$2" add concurrent.txt
        git -C "$2" commit -q -m "feat: moved before delete"
        git -C "$2" rev-parse HEAD > "$3/moved_sha"
        git -C "$2" push -q origin patch/x
    ' _ "$FAKE_ORIGIN_DIR" "$other" "$FAKE"
    rm -rf "$other"
fi
exec git-receive-pack "$@"
HOOK
chmod +x "$FAKE/move-before-delete.sh"
FAKE_ORIGIN_DIR="$(cd ../origin && pwd -P)"; export FAKE_ORIGIN_DIR
: > "$FAKE/trigger_move"
git config remote.origin.receivepack "$FAKE/move-before-delete.sh"
run
expect 0 'branch_cleanup=kept: local branch deleted' yes 'a remote branch moved between check and delete keeps merged status and reports kept'
moved_sha="$(cat "$FAKE/moved_sha" 2>/dev/null || true)"
if [ -n "$moved_sha" ] && [ "$(git -C "$FAKE_ORIGIN_DIR" rev-parse --verify refs/heads/patch/x 2>/dev/null || true)" = "$moved_sha" ]; then
    pass 'a remote branch moved between check and delete survives'
else
    fail 'a remote branch moved between check and delete did not survive'
fi

# Conditional remote deletion: already deleted on origin between check and delete -> still reports deleted.
setup with; checks "$PASSED"; squash
cat > "$FAKE/drop-before-delete.sh" <<'HOOK'
#!/usr/bin/env bash
set -euo pipefail
if [ -f "$FAKE/trigger_drop" ] && ! env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE git -C "$FAKE_WORK" show-ref --quiet --verify refs/heads/patch/x; then
    rm -f "$FAKE/trigger_drop"
    env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE git -C "$FAKE_ORIGIN_DIR" update-ref -d refs/heads/patch/x
fi
exec git-receive-pack "$@"
HOOK
chmod +x "$FAKE/drop-before-delete.sh"
FAKE_ORIGIN_DIR="$(cd ../origin && pwd -P)"; export FAKE_ORIGIN_DIR
: > "$FAKE/trigger_drop"
git config remote.origin.receivepack "$FAKE/drop-before-delete.sh"
run
expect 0 'branch_cleanup=deleted' yes 'a remote branch already gone between check and delete still reports deleted'
refs '' 'already-gone remote branch leaves no tracking ref'

setup with; checks "$PASSED"; view '.state = "MERGED" | .isCrossRepository = true | .mergeCommit = {oid: .headRefOid}'; run
expect 0 'branch_cleanup=kept: not a work branch' no 'a merged fork PR deletes nothing'
refs "$ALL" 'a merged fork PR keeps same-named branches'

# Issue #714: --merge-commit uses --merge while the default remains --squash.
setup with; checks "$PASSED"; run --merge-commit
expect 0 'local_main=synced' yes '--merge-commit merges and syncs main'
if grep -qx "pr merge $PR --merge --match-head-commit $FAKE_HEAD" "$FAKE/calls"; then
    pass '--merge-commit pins --merge to the head SHA'
else
    fail "--merge-commit pins --merge to the head SHA (calls: $(cat "$FAKE/calls"))"
fi
if git merge-base --is-ancestor "$FAKE_HEAD" main && [ "$(git rev-parse main)" != "$FAKE_HEAD" ]; then
    pass '--merge-commit preserves the original commit SHA under a merge commit'
else
    fail '--merge-commit preserves the original commit SHA under a merge commit'
fi

for args in "--validation-unavailable" "--local-validation $FAKE_HEAD" "--pr 7 --head $FAKE_HEAD" "--pr $PR --head abc" "--pr $PR --head $FAKE_HEAD --admin" "--merge-commit --pr" "--pr $PR --head"; do
    RC=0
    # shellcheck disable=SC2086  # each case is a word list
    bash "$SCRIPT" $args >/dev/null 2>&1 || RC=$?
    if [ "$RC" -eq 2 ]; then pass "usage error: ${args##* }"; else fail "usage error: ${args##* }"; fi
done

if ((failures > 0)); then printf '\n%d test(s) failed.\n' "$failures"; exit 1; fi
printf '\nAll merge-pr tests passed.\n'
