# `tests/commands/test-task-manager.sh`

## 目的・役割

`/work`・`/task`・`/task-manager` と3つの skill adapters の unified entry contract を固定文字列で検証する shell contract test。

## 動作の概要

- `/work` の multi-input、atomic preflight、one-time context、single/multi routing、cleanup ownershipを検証する。
- `/work` の blockedBy 判定（入力順内で解決される blocker は停止せず、集合外・順序矛盾・循環は停止）と、`/task-manager` の起動前 blocker 再確認を検証する（issue #519）。
- `/task` の shared delegated mode、supplemental investigation、same-worker continuity、実装レビュー待ちなしの Ready PR handoff、先頭 worker の SHA-bound full-suite evidenceを検証する。
- `/task-manager` が preflight/project investigation/PR creation/reuse policyを複製せず、optional evidence forwarding、independent state、fixed-order deliveryだけを持つことを検証する。
- skill adapters が同じ ownership boundaryを保持することを検証する。
- `/review-merge` の command・skill の存在、単発 read-only レビュー・merge の唯一の正本であること（caller I/O 契約、全モードでの編集・commit・push 禁止、6観点・判定フォーマット・CI/merge 検証・squash merge・ローカル main 同期・`task.md` Phase 3 への正本依存の不在、standalone 前提）、`task.md` / `task-manager.md` Phase 3 からの委譲と重複不在、`/work` 非ルーティング（work.md のログ追記契約が `/review-merge` を command として列挙するため、単語の不在ではなく `review-merge.md`・`/review-merge #`・`review-merge へ` などルーティング語句の不在だけを検証する。issue #503）、削除済みコマンド名の不在、および task.md・review-merge の実行環境固有ツール名の不在を検証する（issue #449, #573）。
- レビューラウンドの一次証拠ベース disposition と PR コメント記録契約（`review-merge.md` の任意 `rebuttals` 入力・初回レビューでの実装者根拠除外・一次証拠による最大1回再評価・観点 6 の反証不可、`task.md` / `task-manager.md` の `fix`/`rebut`/`hold` 分類・再評価を含む最大3回上限・`hold` や未解消対立時の停止と人間エスカレーション・PR コメントへの1行 disposition ログ記録）を検証する（issue #574）。
- AGY（Antigravity CLI）プライマリレビュアーとサブエージェントフォールバック契約（`--model gemini-4-neon-medium` 固定・`--effort` 非指定・`--sandbox` / `--mode plan` / `--disable-slash-commands` / `--print-timeout` / `--add-dir` / `-p` の起動コマンド、`/tmp/claude-code-kit/$SESSION_ID/` 経由の PR データ受け渡し、フォールバック条件・非フォールバック条件、`review_result.reviewer_backend` と最終報告への記録、`SKILL.md` の記述）を検証する（issue #575）。

根拠: `tests/commands/test-task-manager.sh:1-276`

## 重要な設計判断

orchestratorだけでなく3 workflow間のabsence contractも検証し、旧来のDraft PR pipelineやduplicated parent investigationの再導入を防ぐ。

## 統合ポイント

- targets: `components/commands/work.md`, `components/commands/task.md`, `components/commands/task-manager.md`
- related: `tests/commands/test-workflow-contracts.sh`

## 注意事項

static Markdown contract testであり、real workersやGitHub PRを起動しない。

## 変更履歴（git log より自動生成）

- 912cd0a feat(#575): use agy CLI as primary PR reviewer with sub-agent fallback
- 9964359 feat(#574): add evidence-based blocking finding dispositions and PR comment logging (#577)
- 4181dfb feat(#573): move review-and-merge source of truth to review-merge.md (#576)
- 7a3ca7d feat(#519): allow /work batches with blocked-by resolved within input order (#520)
- c287970 fix(#503): stabilize the three always-failing tests (#504)
- 6ff841c feat(#484): remove the work-run observability feature (#496)
- 71616ca test(#457): strengthen task-manager stash report asserts (#458)
- 89f702f docs(#455): report Phase 2 auto stash in final report and Ready PR handoff (#456)
- e13d654 docs: task-manager の取り込み失敗と fast-forward 失敗の停止契約の関係を明文化 (#453) (#454)
- 1cde7c0 feat(#451): remove stash handling from /review-merge and task.md Phase 3 (#452)
