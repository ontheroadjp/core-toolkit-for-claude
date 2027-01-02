#!/usr/bin/env bash
# Tests for the parent issue path: the take-in block runs in a real repository, together with
# pending-log.sh, which the path uses unchanged.
# shellcheck disable=SC2016  # assertion strings below are literal doc excerpts; $ and ` must stay literal
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
COMMANDS="$REPO_DIR/components/commands"
CMD="$COMMANDS/task-manager-parent.md"
PENDING_LOG="$REPO_DIR/components/scripts/pending-log.sh"
TMP_DIR="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "${TMP_DIR:?}"' EXIT
export GIT_CONFIG_GLOBAL="$TMP_DIR/gitconfig" CLAUDE_CODE_KIT_SESSION_ID=parent-path-test CLAUDE_CODE_KIT_TMP_ROOT="$TMP_DIR/kit-tmp"
unset CLAUDE_CODE_KIT_CONTAINER_WORKER
git config --global user.name tester
git config --global user.email test-fixture.invalid
git config --global init.defaultBranch main

failures=0
OUT=""
check() { # <description> <command...>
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
same() { [ "$1" = "$2" ] || { printf 'got: %s\n' "$1"; return 1; }; }
has() { grep -qF -- "$1" <<<"$OUT"; }
contains() { rg -q --fixed-strings -- "$2" "$1"; }

awk '/^```bash take-sub-issue$/ { on = 1; next } /^```$/ { on = 0 } on' "$CMD" >"$TMP_DIR/take.sh"
check 'the take-in block is extracted from the command' test -s "$TMP_DIR/take.sh"

PARENT=parent/10-group
CODE=0
take() { CODE=0; OUT="$(bash "$TMP_DIR/take.sh" "$PARENT" "$@" 2>&1)" || CODE=$?; }
commit_file() { printf '%s\n' "$2" >"$1"; git add "$1"; git commit -q -m "$3"; }
series() { git log --reverse --format=%s "origin/main..$1" | paste -sd'|' -; }
linear() { [ -z "$(git rev-list --merges "origin/main..$1")" ]; }
detached_at() { [ -z "$(git branch --show-current)" ] && [ "$(git rev-parse HEAD)" = "$(git rev-parse "$1")" ]; }

# A repository with the parent branch, and the work of the first sub-issue in two commits.
setup() {
    local root="$TMP_DIR/$1"
    git init -q --bare "$root/origin"
    git clone -q "$root/origin" "$root/repo" 2>/dev/null
    cd "$root/repo"
    commit_file a.txt base init
    git push -q origin main
    git branch --no-track "$PARENT" origin/main
    git switch -q --detach "$PARENT"
    git switch -q -c feat/11-first
    commit_file a.txt wip 'feat(#11): start'
    commit_file first.txt first 'test(#11): finish'
}
second_child() {
    git switch -q -c feat/12-second "$PARENT"
    commit_file a.txt second 'feat(#12): change the same file'
}

# --- taking sub-issues in ---
setup take
take feat/11-first 'feat(#11): first "quoted" title'
check 'a sub-issue is taken in' test "$CODE" -eq 0
check 'its commits become exactly one' same "$(series "$PARENT")" 'feat(#11): first "quoted" title'
check 'the parent branch has the content of the sub-issue' git diff --quiet feat/11-first "$PARENT"
check 'the worktree is detached at the parent branch' detached_at "$PARENT"
tip="$(git rev-parse "$PARENT")"
take feat/11-first 'feat(#11): first "quoted" title'
check 'a rerun succeeds without another commit' same "$CODE $(git rev-parse "$PARENT")" "0 $tip"
second_child
take feat/12-second 'feat(#12): second'
check 'each sub-issue has one commit' same "$(series "$PARENT")" 'feat(#11): first "quoted" title|feat(#12): second'
check 'the series is linear' linear "$PARENT"
check 'the branches of the sub-issues remain' git show-ref --quiet --verify refs/heads/feat/11-first refs/heads/feat/12-second
OUT="$(git branch -d feat/11-first 2>&1)" && CODE=0 || CODE=$?
check 'git refuses -d for a squashed branch, so the report gives -D' test "$CODE" -ne 0

# --- interruption, failure and mismatch ---
setup interrupted
git switch -q "$PARENT"
git merge -q --squash feat/11-first >/dev/null
take feat/11-first 'feat(#11): first'
check 'a run interrupted before the commit is continued' same "$CODE $(series "$PARENT")" '0 feat(#11): first'
second_child
printf 'unfinished\n' >>a.txt
git commit -qam 'feat(#12): failed attempt'
check 'a failed sub-issue leaves the completed ones on the parent branch' same "$(series "$PARENT")" 'feat(#11): first'
check 'nothing is pushed on a failure' same "$(git ls-remote --heads origin | sed 's/.*refs/refs/')" refs/heads/main

setup mismatch
git switch -q "$PARENT"
commit_file other.txt other 'feat(#13): unrelated'
tip="$(git rev-parse "$PARENT")"
take feat/11-first 'feat(#11): first'
check 'a sub-issue that does not start from the parent branch is refused' test "$CODE" -ne 0
check 'the refusal adds no commit' same "$(git rev-parse "$PARENT")" "$tip"

# --- pending-log.sh through a whole run ---
host_log() { OUT="$(bash "$PENDING_LOG" "$@" 2>&1)"; }
worker_log() { OUT="$(CLAUDE_CODE_KIT_CONTAINER_WORKER=1 bash "$PENDING_LOG" "$@" 2>&1)"; }
mistake() { # <summary> <issue_pr>
    cat >"$TMP_DIR/entry" <<ENTRY
### $1
date: 2026-12-29
agent: 親
workflow: task
step: task Phase 1
issue_pr: $2
category: other
detected_by: self
what_happened: $1
root_cause: 不明
impact: なし
preventable_by: none
improvement: なし
status: open
ENTRY
}
LOG=logs/log_ai_mistakes.md
# The parent saves an entry while the sub-issue is planned; the worker takes it over by its ID.
hand_over() { # <summary> <issue>
    local id
    mistake "$1" "$2"
    host_log add mistakes pre-pr "$TMP_DIR/entry"
    id="$(cut -f2 <<<"$OUT" | cut -d' ' -f1)"
    git switch -q -c "feat/${2#\#}-log"
    worker_log link "$2" "$id"
    worker_log absorb "$2"
}

setup logs
git switch -q --detach "$PARENT"
hand_over 'first mistake' '#11'
check 'the worker of the first sub-issue takes over the entry' has $'this-work\tadded'
git add "$LOG"; git commit -q -m 'chore(#11): logs'
take feat/11-log 'feat(#11): first'
hand_over 'second mistake' '#12'
check 'the next worker takes over its own entry' has $'this-work\tadded'
check 'the entry of the earlier sub-issue is held by its branch' has 'claimed by the branch feat/11-log'
check 'no entry is treated as other work' not has other-work
git add "$LOG"; git commit -q -m 'chore(#12): logs'
take feat/12-log 'feat(#12): second'
git switch -q "$PARENT"
check 'link with the number of the parent PR succeeds' host_log link '#10 / PR #7'
mistake 'review mistake' '#10 / PR #7'
worker_log add mistakes post-pr "$TMP_DIR/entry"
worker_log absorb '#10 / PR #7'
check 'an entry of the review is added to the parent branch' has $'this-work\tadded'
git add "$LOG"; git commit -q -m 'chore(#10): logs'
check 'each entry is in the log once' same "$(grep -c '^### 2026-.* mistake$' "$LOG")" 3
# GitHub rewrites the SHAs when it rebases.
git push -q origin "$(git commit-tree -p origin/main -m rebased "$PARENT^{tree}"):main"
git fetch -q origin
git switch -q -c feat/20-next origin/main
git branch -q -D "$PARENT"
worker_log absorb '#20'
check 'later work does not get the delivered entries again' same "$OUT" ''
check 'later work leaves the log unchanged' git diff --quiet

# --- contracts ---
WORK="$COMMANDS/work.md"
TASK_MANAGER="$COMMANDS/task-manager.md"
check 'the file says that it is internal' contains "$CMD" '`/work`・`/work-multi` からだけ到達します。直接起動する入口ではなく、スキルもありません'
check 'no skill is registered' not test -e "$REPO_DIR/components/skills/task-manager-parent"
check 'work.md stops when the file is not installed' contains "$WORK" 'ファイルがなければ、対象リポジトリで `install.sh` を再実行するよう案内して終了する'
check 'work.md delegates only an accepted parent issue' contains "$WORK" '親 issue の受付を通した場合だけ'
check 'work.md still stops when parents are mixed with other issues' contains "$WORK" '単独で指定された、open な native sub-issue を持つ親 issue は除く'
check 'the standalone path does not load the file' not contains "$TASK_MANAGER" task-manager-parent
check 'pending sub-issues are not implemented' contains "$CMD" '`pending` ラベル（完全一致）のある open な sub-issue は「対象外」とし'
check 'a selection that leaves sub-issues out waits for approval' contains "$CMD" '承認されるまで Phase 1 へ進まない'
check 'child checks gate intake' contains "$CMD" 'child で実行する。成功時だけ「取り込み」'
check 'combined delivery uses parent mode' contains "$CMD" '`/git-pr` を parent で実行'
check 'sub-issues that were left out stay open' contains "$CMD" '対象外の sub-issue と、配送していない子は close しない'
check 'each sub-issue has its own approval and worker' contains "$CMD" 'プランの承認は子ごとに行い、worker も子ごとに新しく `start` する'
check 'a failure creates no PR' contains "$CMD" 'push も PR 作成もせず、次の子も始めない'
check 'sub-issues are closed by the PR and the parent is not' contains "$CMD" '`#<P>` には close キーワードを付けない'
check 'fixes start a fresh worker of the sub-issue' contains "$CMD" '指摘が属する子の `worker_agent` で新しい会話を始める'
check 'fixes resume no implementer' not contains "$CMD" 'resume --approved'
check 'child approval skips history' contains "$CMD" '`<entry>` 以降を `parent`'
check 'fixes work on the parent branch' contains "$CMD" '`Branch` は `parent/<P>-<slug>`'
check 'task-manager.md has the section: **修正 worker' contains "$COMMANDS/task-manager.md" '**修正 worker（'
check 'fixes never rewrite the history' contains "$CMD" '履歴の書き換えと force push はしない'
check 'branches are deleted only by the user' contains "$CMD" 'AI はこのコマンドを実行しない'
check 'a refused rebase is not replaced with a squash' contains "$COMMANDS/review-merge.md" '拒否されても squash merge で代替しない'
# The file refers to these sections instead of repeating them, so a rename must show up here.
for section in '**plan 承認後（親が行う）**' '**container handoff 後（親が行う）**' '**失敗と中断**' \
    '## Phase 1: serial worker lifecycle' '## Phase 2: independent approval relay' \
    '## Phase 3: fixed-order review and delivery' '## Phase 4: return to /work'; do
    check "task-manager.md has the section: $section" contains "$TASK_MANAGER" "$section"
done

if ((failures > 0)); then printf '\n%d task-manager-parent test(s) failed.\n' "$failures"; exit 1; fi
printf '\nAll task-manager-parent tests passed.\n'
