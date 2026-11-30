# `components/skills/work/SKILL.md`

## 目的・役割

Codex が user-requested `/work` を実行する adapter。単一・複数 issue の唯一の implementation entry と session owner であることを固定する。

## 動作の概要

`components/commands/work.md` を完全に読み、complete input の atomic validation、project context handoff、workspace cleanup/stash restoration ownership を維持して実行する。

根拠: `components/skills/work/SKILL.md:1-28`

## 統合ポイント

- source: `components/commands/work.md`
- multi-issue delegate: `components/skills/task-manager/SKILL.md`
- issue worker: `components/skills/task/SKILL.md`

## 注意事項

adapter は workflow を再解釈せず、command source を直接編集しない。

## 変更履歴（git log より自動生成）

- f52dd59 feat(#400): unify work entry point
- d034a50 refactor(#60): drop self-referencing symlinks and add work wrapper

このスキルと委譲先が参照する toolkit の `commands/<name>.md` は、実行 agent に応じて `.claude/commands/<name>.md` または `.codex/commands/<name>.md` から読む。対象リポジトリ自身の `commands/` とは区別する。根拠: `components/skills/work/SKILL.md:8`。
