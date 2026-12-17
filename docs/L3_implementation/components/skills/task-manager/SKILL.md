# `components/skills/task-manager/SKILL.md`

## 目的・役割

`/work` から valid handoff を受けた場合だけ、2〜3件の delegated task workers を管理する internal batch orchestrator adapter。

## 動作の概要

1. command sourceを完全に読む。
2. `/work` の accepted issue と complete project context がなければ停止する。
3. 最大3つのreal workerへ delegated `components/commands/task.md` を実行させる。
4. plan approval を独立させ、Ready PR のレビュー・merge は親が入力順に行う。
5. Ready PR のレビュー・merge ループ（最大3回、単発レビュー・merge は `commands/review-merge.md` へ委譲）を親として input order で実行する（`task-manager.md` Phase 3）。
6. completion/failure/worktree stateを `/work`へ返し、cleanup/stashを所有しない。

根拠: `components/skills/task-manager/SKILL.md:1-30`

## 重要な設計判断

skillは `/work` と `/task` のlogicを複製せず、worker continuity、non-blocking approval、fixed-order delivery、cleanup return boundaryだけを固定する。

## 統合ポイント

- source: `components/commands/task-manager.md`
- worker: `components/commands/task.md`
- review/merge: `components/commands/review-merge.md`（`task-manager.md` Phase 3 から呼び出す）
- caller: `components/commands/work.md`

## 注意事項

standalone entry ではなく、task-workerも公開しない。

## 変更履歴（git log より自動生成）

- 09d6486 feat(#573): move review-and-merge source of truth to review-merge.md
- 1e3a4cc feat(#445): parent agent reviews and merges Ready PRs; remove git-pr-merge, review-resolve, codex-review (#446)
- 6085a27 refactor(#422): separate project and global installation (#423)

このスキルと委譲先が参照する toolkit の `commands/<name>.md` は、実行 agent に応じて `.claude/commands/<name>.md` または `.codex/commands/<name>.md` から読む。対象リポジトリ自身の `commands/` とは区別する。根拠: `components/skills/task-manager/SKILL.md:8`。
