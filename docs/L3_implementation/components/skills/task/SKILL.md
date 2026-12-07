# `components/skills/task/SKILL.md`

## 目的・役割

active parent workflow が ordinary または delegated issue-specific implementation を委譲した場合に `components/commands/task.md` を実行する adapter。

## 動作の概要

delegated mode では `/work` context を再利用し、plan approval から同じ worker で implementation、docs、validation、Ready PR 作成まで進む。Ready PR の merge・レビュー起動・main 取り込み、parent cleanup、stash restoration は行わない（親が行う）。通常モードでは Ready PR 作成後に `task.md` Phase 3 のレビュー・merge を自分で実行する。

根拠: `components/skills/task/SKILL.md:1-27`

## 統合ポイント

- source: `components/commands/task.md`
- callers: `components/commands/work.md`, `components/commands/task-manager.md`

## 注意事項

standalone user entry として workflow authority を拡張しない。

## 変更履歴（git log より自動生成）

- f52dd59 feat(#400): unify work entry point
- 5863791 docs(skills): update command paths to use ~/.codex prefix
- 287dcc9 feat(#25): add components/skills/ directory and update repo.profile.json

このスキルと委譲先が参照する toolkit の `commands/<name>.md` は、実行 agent に応じて `.claude/commands/<name>.md` または `.codex/commands/<name>.md` から読む。対象リポジトリ自身の `commands/` とは区別する。根拠: `components/skills/task/SKILL.md:8`。
