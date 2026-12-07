# `tests/commands/test-task-manager.sh`

## 目的・役割

`/work`・`/task`・`/task-manager` と3つの skill adapters の unified entry contract を固定文字列で検証する shell contract test。

## 動作の概要

- `/work` の multi-input、atomic preflight、one-time context、single/multi routing、cleanup ownershipを検証する。
- `/task` の shared delegated mode、supplemental investigation、same-worker continuity、実装レビュー待ちなしの Ready PR handoff、先頭 worker の SHA-bound full-suite evidenceを検証する。
- `/task-manager` が preflight/project investigation/PR creation/reuse policyを複製せず、optional evidence forwarding、independent state、fixed-order deliveryだけを持つことを検証する。
- skill adapters が同じ ownership boundaryを保持することを検証する。
- `/review-merge` の command・skill の存在、task.md Phase 3 への参照、判定フォーマットの非複製、standalone 前提（Draft・fork・base 停止、head SHA 固定、明示呼び出しが merge 承認）、`/work` 非ルーティング、削除済みコマンド名の不在、および task.md・review-merge の実行環境固有ツール名の不在を検証する（issue #449）。

根拠: `tests/commands/test-task-manager.sh:1-103`

## 重要な設計判断

orchestratorだけでなく3 workflow間のabsence contractも検証し、旧来のDraft PR pipelineやduplicated parent investigationの再導入を防ぐ。

## 統合ポイント

- targets: `components/commands/work.md`, `components/commands/task.md`, `components/commands/task-manager.md`
- related: `tests/commands/test-workflow-contracts.sh`

## 注意事項

static Markdown contract testであり、real workersやGitHub PRを起動しない。

## 変更履歴（git log より自動生成）

- f9a5d08 fix(#441): remove pre-PR implementation approval
- 6085a27 refactor(#422): separate project and global installation (#423)
- 2d48015 refactor(#414): replace the task-manager approved-head chain with fully-serial, worktree-free implementation (#415)
- 118ab35 feat(#412): chain delegated task-manager workers on the predecessor approved PR head (#413)
- ff0872c feat(#408): carry resolved command and helper paths in worker payload (#409)
- 3a2f223 feat(#406): forbid batching approval gates across task-manager issues (#407)
- 29b88f2 feat(#404): reuse SHA-bound full-suite validation (#405)
- 9fc5b9a feat(#401): add structured work run observability (#403)
- 72a11b5 feat(#400): unify work entry point (#402)
- b3d7d3b feat(#398): stream task-manager issue pipelines (#399)

## Work-run coverage

task-managerが親 `work_run_id`、issue-specific approval wait、approved head correlationを保持することを固定文字列で検証する。

根拠: `tests/commands/test-task-manager.sh:80-82`
