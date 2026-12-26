#!/usr/bin/env bash
# shellcheck disable=SC2016  # assertion strings intentionally contain literal Markdown backticks
set -euo pipefail

REPO_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
CMD="$REPO_DIR/components/commands/new-issue.md"

failures=0
pass() { printf 'PASS: %s\n' "$1"; }
fail() { printf 'FAIL: %s\n' "$1"; failures=$((failures + 1)); }

assert_contains() {
  if grep -qF -- "$2" "$1"; then pass "$3"; else fail "$3"; fi
}
assert_absent() {
  if grep -qF -- "$2" "$1"; then fail "$3"; else pass "$3"; fi
}

assert_contains "$CMD" '#### 依存関係（blocked by）の宣言（複数 issue のバッチのみ）' 'Step 4 declares blocked by dependencies'
assert_contains "$CMD" '含めるのは技術的依存のみ' 'only technical dependencies are declared'
assert_contains "$CMD" '依存関係はドラフト・ラベルと同じ単一承認に含めて提示する' 'dependencies are approved in the single approval'
assert_contains "$CMD" '宣言した `blocked by` 依存関係' 'single approval authorizes the declared dependencies'
assert_contains "$CMD" 'gh issue edit <blocked issue number> --add-blocked-by <blocker issue number>' 'Step 5 sets blocked_by via gh issue edit'
assert_contains "$CMD" '親子issue化したバッチ・単体分割のバッチの両方が対象' 'dependencies apply to parent/child and independent batches'
assert_contains "$CMD" '作成済みの issue は rollback しない' 'failure does not roll back created issues'
assert_contains "$CMD" '失敗した関係（blocked issue・blocker・エラー内容）を Step 6 で報告する' 'failed relations are reported'
assert_contains "$CMD" '新しい承認や許可リストの追加は必要としない' 'no new approval scope is required'
assert_contains "$CMD" '設定した `blocked_by` 依存関係（blocked issue → blocker）を一覧し' 'Step 6 reports created dependencies'
assert_contains "$CMD" '本文・コメントへフォールバックしない' 'no prose/comment fallback for dependencies'

# The agent decides the issue structure; the user only sees it in the single approval.
assert_contains "$CMD" '### Step 3: スコープ判定（AI が決定する）' 'Step 3 is decided by the agent'
assert_absent "$CMD" 'ユーザー選択必須' 'Step 3 no longer requires a user selection'
assert_absent "$CMD" 'ユーザーが選択するまで' 'Step 3 does not block on a user selection'
assert_contains "$CMD" '不足している事実だけを Step 2 に戻って確認する' 'missing facts are asked for instead of a structure'
assert_contains "$CMD" '- Step 3 で決定した issue の形態と、その理由' 'single approval presents the structure and its reason'
assert_contains "$CMD" '- 形態の変更を求められた場合:' 'a requested structure change leads to redrafting'
assert_contains "$CMD" 'まとめて承認しますか？' 'the single approval before creation is retained'

# Step order: dependency setting happens after sub-issue linking and before Step 6.
sub=$(grep -n '各子issueを親issueの native sub-issue として紐付ける' "$CMD" | head -1 | cut -d: -f1)
dep=$(grep -n 'blocked by` 依存関係の設定' "$CMD" | head -1 | cut -d: -f1)
s6=$(grep -n '^### Step 6' "$CMD" | head -1 | cut -d: -f1)
if [ -n "$sub" ] && [ -n "$dep" ] && [ -n "$s6" ] && [ "$sub" -lt "$dep" ] && [ "$dep" -lt "$s6" ]; then
  pass 'dependency setting is ordered after sub-issue linking and before Step 6'
else
  fail 'dependency setting is ordered after sub-issue linking and before Step 6'
fi

# Approval scope must not be widened by this feature.
assert_absent "$CMD" 'tool:gh_dependency_write' 'no new session-approved category is introduced'

if [ "$failures" -ne 0 ]; then printf '%s failure(s)\n' "$failures"; exit 1; fi
printf 'All new-issue contract tests passed\n'
