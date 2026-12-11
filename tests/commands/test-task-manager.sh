#!/usr/bin/env bash
# shellcheck disable=SC2016  # assertion strings intentionally contain literal Markdown backticks
set -euo pipefail

REPO_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
WORK="$REPO_DIR/components/commands/work.md"
TASK="$REPO_DIR/components/commands/task.md"
TASK_MANAGER="$REPO_DIR/components/commands/task-manager.md"
WORK_SKILL="$REPO_DIR/components/skills/work/SKILL.md"
TASK_SKILL="$REPO_DIR/components/skills/task/SKILL.md"
TASK_MANAGER_SKILL="$REPO_DIR/components/skills/task-manager/SKILL.md"
GIT_PR="$REPO_DIR/components/commands/git-pr.md"
REVIEW_MERGE="$REPO_DIR/components/commands/review-merge.md"
REVIEW_MERGE_SKILL="$REPO_DIR/components/skills/review-merge/SKILL.md"

failures=0

assert_contains() {
  local file=$1 pattern=$2 description=$3
  if rg -q --fixed-strings -- "$pattern" "$file"; then
    printf 'PASS: %s\n' "$description"
  else
    printf 'FAIL: %s\n' "$description"
    failures=$((failures + 1))
  fi
}

assert_absent() {
  local file=$1 pattern=$2 description=$3
  if rg -q --fixed-strings -- "$pattern" "$file"; then
    printf 'FAIL: %s\n' "$description"
    failures=$((failures + 1))
  else
    printf 'PASS: %s\n' "$description"
  fi
}

# /work is the atomic, unified entry point.
assert_contains "$WORK" '/work #123 #456 #789' 'work documents multi-issue input'
assert_contains "$WORK" 'Phase 0: atomic read-only preflight' 'work owns atomic preflight'
assert_contains "$WORK" '^#[1-9][0-9]*$' 'work validates every issue token'
assert_contains "$WORK" 'invocation 全体を終了' 'one invalid issue stops the complete invocation'
assert_contains "$WORK" '全 issue が implementation-ready' 'all issues must pass before mutation'
assert_contains "$WORK" 'project-wide context を一度だけ取得' 'project context is acquired once'
assert_contains "$WORK" '2〜3件の accepted issue' 'multi-issue input routes to task-manager'
assert_contains "$WORK" 'multi-issue `/patch` は対象外' 'mixed patch batches remain out of scope'
assert_contains "$WORK" '#### blockedBy の判定' 'work defines the blockedBy judgement'
assert_contains "$WORK" '入力に含まれ、blocked issue より前の位置にある' 'work allows blockers ordered earlier within the batch'
assert_contains "$WORK" '順序の矛盾' 'work stops on blocker order contradictions'
assert_contains "$WORK" '循環' 'work stops on dependency cycles'
assert_contains "$WORK" 'blocker が open で入力に含まれない: 停止する' 'work stops on open blockers outside the batch'
assert_absent "$WORK" '- open `blockedBy`' 'work no longer stops on any open blockedBy'
assert_contains "$TASK_MANAGER" '全 blocker が `CLOSED` であることを' 'task-manager re-checks blockers before launching a worker'
assert_contains "$WORK" 'stash restoration' 'work owns final stash restoration state'

# /task has one shared ordinary/delegated implementation contract.
assert_contains "$TASK" '### delegated worker mode' 'task defines delegated worker mode'
assert_contains "$TASK" 'shortest-path supplemental investigation' 'delegated task limits supplemental investigation'
assert_contains "$TASK" '同じ worker' 'delegated task preserves worker continuity'
assert_contains "$TASK" 'Ready PR handoff' 'delegated task returns a Ready PR handoff'
assert_contains "$TASK" 'full_validation_evidence:' 'delegated task returns SHA-bound full validation evidence'
assert_contains "$TASK" '全 delegated worker は' 'every delegated worker runs the up-front full suite'
assert_contains "$TASK" 'issue につき1回だけ' 'the full suite runs once per issue implementation'
assert_contains "$TASK" 'base は payload の `Base SHA`（latest `origin/main`' 'delegated worker validation evidence is bound to latest origin/main'
assert_absent "$TASK" 'Predecessor approved head' 'no predecessor-head merge remains in task delegated mode'
assert_absent "$TASK" 'merge position k≥2' 'the merge-position special-casing is gone from task'
assert_absent "$TASK" '後続 worker は PR preparation では targeted validation に留める' 'the merge-position-1-only full-suite restriction is gone'
assert_contains "$TASK" 'parent cleanup・stash restoration' 'delegated task does not own parent cleanup'
assert_absent "$TASK" 'gh pr create --draft' 'delegated task does not introduce Draft-only delivery'
assert_contains "$TASK" 'payload の絶対パス（`Command root`）から直接読む' 'delegated task reads command/helper files from payload paths'
assert_contains "$TASK" 'ファイルシステム探索はしない' 'delegated task does not search the filesystem for command/helper files'

# task-manager contains orchestration, not duplicated work/task logic.
assert_contains "$TASK_MANAGER" 'internal batch orchestrator' 'task-manager is internal orchestration'
assert_contains "$TASK_MANAGER" 'input validation、issue readiness、project-wide investigation を再実行しない' 'task-manager reuses work preflight'
assert_contains "$TASK_MANAGER" 'delegated `commands/task.md` を完全に Read' 'workers execute the shared task workflow'
assert_contains "$TASK_MANAGER" 'source/test/docs の調査・plan・実装・validation・PR 作成契約を親で複製しない' 'task-manager does not duplicate task contracts'
assert_contains "$TASK_MANAGER" 'MAX_TASK_WORKERS = 1' 'only one delegated worker runs at a time'
for state in investigating awaiting_plan_approval implementing awaiting_pr_approval completed failed; do
  assert_contains "$TASK_MANAGER" "$state" "state $state is defined"
done
assert_contains "$TASK_MANAGER" 'worker message を到着順に処理' 'approval results are streamed'
assert_contains "$TASK_MANAGER" 'ユーザー承認ゲートなし' 'Ready PR human gate is replaced by sub-agent review'
assert_contains "$TASK_MANAGER" 'Command root: <absolute project-local commands dir for the executing agent' 'worker payload carries the resolved command root'
assert_contains "$TASK_MANAGER" 'Read <Command root>/task.md completely' 'worker reads task.md from the payload command root'
assert_contains "$TASK_MANAGER" '複数 issue の plan gate を1つのプロンプトに束ねて提示すること' 'task-manager forbids batching gates across issues'
assert_contains "$TASK_MANAGER" '複数 issue をまとめて承認・却下させること' 'task-manager forbids one approval covering multiple issues'
assert_contains "$TASK_MANAGER" 'cross-issue の待ちは1つだけ' 'the only cross-issue wait is launching the next worker after the predecessor is delivered'
assert_contains "$TASK_MANAGER" '状態遷移のない進捗ナレーション' 'task-manager suppresses idle progress-narration turns'
assert_contains "$TASK" '実装レビューの確認を待たずに' 'task proceeds without pre-PR implementation approval'
assert_absent "$TASK" 'approval_kind=implementation' 'task emits no implementation approval wait'
assert_absent "$TASK_MANAGER" '実装レビュー' 'task-manager has no implementation review gate'
assert_contains "$TASK_MANAGER" '先行 issue がすべて `completed`' 'delivery remains in input order'
assert_contains "$TASK_MANAGER" '「Phase 3: 親エージェントによる Ready PR レビュー・merge」を完全に Read' 'task-manager runs the task.md parent review/merge loop'
assert_absent "$TASK_MANAGER" 'git-pr-merge' 'task-manager has no git-pr-merge reference'
assert_contains "$TASK_MANAGER" '同じ worker を `/task-manager` が resume' 'task-manager resumes the same worker for fixes'
assert_contains "$TASK_MANAGER" 'return to /work' 'task-manager returns lifecycle state to work'
assert_contains "$TASK_MANAGER" 'parent workspace、stash、force cleanup を操作しない' 'task-manager does not own cleanup'
assert_absent "$TASK_MANAGER" 'gh pr create --draft' 'task-manager no longer duplicates PR creation'
assert_absent "$TASK_MANAGER" 'README の Features・Design Principles・Usage' 'task-manager no longer duplicates project investigation'

# Skill adapters preserve the unified ownership boundaries.
assert_contains "$WORK_SKILL" 'single and multiple issue input' 'work skill exposes unified entry'
assert_contains "$WORK_SKILL" 'workspace cleanup and stash restoration' 'work skill preserves cleanup ownership'
assert_contains "$TASK_SKILL" 'delegated worker mode' 'task skill supports delegated execution'
assert_contains "$TASK_SKILL" 'Ready PR creation' 'task skill preserves Ready PR delivery'
assert_contains "$TASK_MANAGER_SKILL" 'only when commands/work.md routes' 'task-manager skill is internal'
assert_contains "$TASK_MANAGER_SKILL" 'Without a valid `/work` handoff' 'direct task-manager invocation stops'
assert_contains "$TASK_MANAGER_SKILL" 'never own parent workspace cleanup or stash restoration' 'task-manager skill returns cleanup to work'
assert_contains "$TASK_MANAGER" 'full_validation_evidence' 'task-manager keeps the per-issue full validation evidence'

# Serial model (issue #414): fully-serial, worktree-free implementation from post-squash latest main.
assert_contains "$TASK_MANAGER" '完全直列' 'task-manager processes issues fully serially'
assert_contains "$TASK_MANAGER" 'accepted issue を入力順に**1件ずつ**処理する' 'issues are handled one at a time in input order'
assert_contains "$TASK_MANAGER" '`#(k+1)` の worker は `#k` が `origin/main` に squash merge されて `completed` になってから起動する' 'the next worker starts only after the predecessor is squash-merged'
assert_contains "$TASK_MANAGER" 'per-issue worktree を作らない' 'task-manager creates no per-issue worktree'
assert_contains "$TASK_MANAGER" '共有 working tree 上で作業ブランチ' 'the delegated worker branches in the shared working tree'
assert_contains "$TASK_MANAGER" 'latest `origin/main` へ fast-forward する' 'the shared tree is fast-forwarded to latest origin/main before each worker'
assert_contains "$TASK_MANAGER" 'Base SHA: <full latest origin/main SHA at this worker' "worker payload's Base SHA is the launch-time latest origin/main"
assert_absent "$TASK_MANAGER" 'Predecessor approved head' 'no predecessor-approved-head payload field remains'
assert_absent "$TASK_MANAGER" 'chain' 'no approved-head chain framing remains'
assert_contains "$TASK_MANAGER" 'creating a separate worktree' 'the worker is forbidden from creating a separate worktree'
assert_contains "$TASK_MANAGER" '`validated_head_sha`・`validated_base_sha` と完全一致' 'evidence reuse requires strict SHA equality'

# Parent-agent review and merge loop (task.md Phase 3).
assert_contains "$TASK" '### Phase 3: 親エージェントによる Ready PR レビュー・merge' 'task defines the parent review/merge phase'
assert_contains "$TASK" '毎回**サブエージェントを新規コンテキストで起動**する' 'reviewer is a fresh sub-agent every round'
assert_contains "$TASK" 'verdict: approve | changes_requested' 'review verdict format is defined'
assert_contains "$TASK" '個人情報（氏名・メールアドレス・ユーザー固有の絶対パス' 'review covers personal information'
assert_contains "$TASK" '**常に blocking**' 'personal/secret findings are always blocking'
assert_contains "$TASK" '最大3回' 'review is capped at three rounds'
assert_contains "$TASK" '**merge せず**終了する' 'merge is skipped when review never passes'
assert_contains "$TASK" '`/git-pr` の再実行はしない' 'fixes update the existing PR instead of recreating it'
assert_contains "$TASK" '--match-head-commit <reviewed_head_sha>' 'merge is bound to the reviewed head'
assert_contains "$TASK" 'git checkout main && git pull --ff-only origin main' 'local main is refreshed after merge'
assert_contains "$TASK" 'この Phase を実行しない' 'delegated worker does not review or merge'
assert_contains "$TASK" '**全 check が success** であることを必須とする' 'merge requires all CI checks to succeed when CI exists'
assert_contains "$TASK" 'pending / in_progress の check がある場合は merge せず' 'pending CI checks block merge'
assert_contains "$TASK" 'CI が失敗した PR をローカルテスト成功で merge してはならない' 'local tests cannot override failing CI'
assert_contains "$TASK" 'CI check が1つも存在しない場合に限り' 'local tests substitute CI only when no CI exists'
assert_contains "$TASK" '3回連続で無効なら merge せず停止' 'invalid-verdict retries are capped'
assert_contains "$TASK" '3回目が `approve` でも、merge 前に head' 'head drift after the final approve stops without merging'
assert_contains "$TASK" '6観点すべてについて1行ずつ' 'review verdict requires per-criterion results'
assert_contains "$TASK" '1つでも欠落・空欄の出力は形式不正' 'missing criteria make the verdict malformed'
assert_contains "$TASK" '「merge 済み・ローカル main 未同期」と実行すべきコマンド' 'final report states unsynced local main with the command to run'
assert_contains "$TASK" '作業ツリーの状態を決める責務を持たない' 'phase 3 does not own working tree state'
assert_contains "$TASK" '停止せず「merge 済み・ローカル main 未同期」' 'sync failure is report-only'
assert_contains "$TASK_MANAGER" '次 issue 起動前の fast-forward（Phase 1 手順1）が失敗した時点で既存の停止契約に従う' 'next-issue fast-forward failure follows existing stop contract'
assert_contains "$TASK_MANAGER" '当該 issue は `completed` のまま' 'sync failure keeps the issue completed'
assert_contains "$REVIEW_MERGE" '`git status --porcelain` が空でなければ、変更を加えずに停止' 'review-merge stops without changes on a dirty tree'
assert_contains "$TASK" '復元方法（`git stash pop`）' 'phase 2 auto stash is reported with restore method'
assert_contains "$TASK" '復元方法 `git stash pop` も含む' 'delegated handoff lists the phase 2 stash name and restore method'
assert_contains "$TASK_MANAGER" '保持し、`/work` への最終報告にそのまま含める。補完・推測・stash 操作は行わない。' 'task-manager relays worker phase 2 stash report verbatim without completing, guessing, or touching stash'
assert_absent "$TASK" 'task-merge: auto stash' 'phase 3 creates no merge stash'
assert_absent "$TASK" 'dirty なら stash せず停止' 'delegated phase 3 does not stop on dirty'
assert_absent "$TASK_MANAGER" 'stash せず停止' 'task-manager does not stop on dirty after merge'
assert_absent "$REVIEW_MERGE" 'auto stash' 'review-merge creates no stash'
assert_absent "$REVIEW_MERGE" 'git stash' 'review-merge does not touch stash'
assert_contains "$TASK_MANAGER" '全 check success を必須とし、failure・pending では merge しない' 'task-manager requires green CI before merge'
assert_contains "$TASK_MANAGER" '`criteria` の6行を必須' 'task-manager requires per-criterion review results'
assert_contains "$TASK_MANAGER" '連続2回まで' 'task-manager caps invalid-verdict retries'
assert_absent "$WORK" 'Ready PR 作成で完了し' 'work.md no longer says /task ends at Ready PR creation'
assert_absent "$WORK" 'plan / PR approval wait' 'work.md no longer mentions a PR approval wait'
assert_contains "$WORK" '`commands/task.md` Phase 3 に従い親が新規サブエージェントでレビュー' 'work.md points at the task.md Phase 3 parent review'
assert_absent "$TASK_SKILL" 'merge the Ready PR, or take ownership' 'task skill has no unconditional merge ban'
assert_contains "$TASK_SKILL" 'In ordinary mode, run the Phase 3 review and merge yourself' 'task skill lets ordinary mode run Phase 3'
assert_contains "$TASK" '数分待って再確認し、それでも0件なら merge せず停止して報告する' 'zero CI checks with workflows wait then stop'
assert_contains "$TASK" '待機には上限' 'pending CI wait is bounded'
assert_contains "$TASK_MANAGER" '当該 issue は `completed` のまま' 'sync failure after merge keeps the issue completed'
for removed in git-pr-merge review-resolve codex-review; do
  assert_absent "$TASK" "$removed" "task has no $removed reference"
  assert_absent "$GIT_PR" "$removed" "git-pr has no $removed reference"
done

# Standalone /review-merge (issue #449): task.md Phase 3 stays the single source of truth.
assert_contains "$REVIEW_MERGE" '# /review-merge' 'review-merge command exists'
assert_contains "$REVIEW_MERGE_SKILL" 'name: review-merge' 'review-merge skill exists'
assert_contains "$REVIEW_MERGE_SKILL" 'Read `commands/review-merge.md`' 'review-merge skill reads its command'
assert_contains "$REVIEW_MERGE" '「Phase 3: 親エージェントによる Ready PR レビュー・merge」' 'review-merge references task.md Phase 3'
assert_contains "$REVIEW_MERGE" '完全に Read' 'review-merge reads task.md Phase 3 completely'
assert_absent "$REVIEW_MERGE" 'verdict:' 'review-merge does not duplicate the Phase 3 verdict format'
assert_absent "$REVIEW_MERGE" '1_completion' 'review-merge does not duplicate the Phase 3 criteria'
assert_contains "$REVIEW_MERGE" 'isDraft が true' 'review-merge stops on Draft PRs'
assert_contains "$REVIEW_MERGE" 'isCrossRepository が true' 'review-merge stops on fork PRs'
assert_contains "$REVIEW_MERGE" 'baseRefName が `main` でない' 'review-merge stops on non-main base'
assert_contains "$REVIEW_MERGE" 'headRefOid' 'review-merge fixes the head SHA'
assert_contains "$REVIEW_MERGE" '明示的に呼ぶこと自体が「approve なら squash merge してよい」という承認' 'review-merge invocation is the merge approval'
assert_contains "$REVIEW_MERGE" 'non-blocking 指摘の一覧' 'review-merge final report lists non-blocking findings'
assert_contains "$REVIEW_MERGE" 'レビュー回数と各回の判定' 'review-merge final report lists review rounds'
assert_contains "$TASK" '`/review-merge` で行う' 'task.md hands off to /review-merge when sub-agents cannot be launched'
# work.md may name /review-merge in the log-append contract's command list; only routing phrases are forbidden.
for routing in 'review-merge.md' '/review-merge #' 'review-merge へ' 'review-merge を呼' 'review-merge を Read' 'review-merge に委譲'; do
  assert_absent "$WORK" "$routing" "work.md does not route to review-merge ('$routing')"
done
for removed in git-pr-merge review-resolve codex-review; do
  assert_absent "$REVIEW_MERGE" "$removed" "review-merge has no $removed reference"
  assert_absent "$REVIEW_MERGE_SKILL" "$removed" "review-merge skill has no $removed reference"
done
# Commands are shared across agent runtimes: no runtime-specific tool names.
for tool_name in 'Agent ツール' 'Agent tool' 'Task ツール' 'Task tool'; do
  for f in "$TASK" "$REVIEW_MERGE" "$REVIEW_MERGE_SKILL"; do
    assert_absent "$f" "$tool_name" "$(basename "$(dirname "$f")")/$(basename "$f") has no '$tool_name'"
  done
done

if ((failures > 0)); then
  printf '\n%d unified work contract test(s) failed.\n' "$failures"
  exit 1
fi

printf '\nAll unified work contract tests passed.\n'
