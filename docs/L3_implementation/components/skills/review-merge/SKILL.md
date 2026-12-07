# `components/skills/review-merge/SKILL.md`

## 目的・役割

`/review-merge` を skill として利用可能にする薄い wrapper。workflow 定義は `components/commands/review-merge.md` を唯一の source of truth とし、レビュー・merge の規則は同 command が Read させる `components/commands/task.md` Phase 3 に従う。

根拠: `components/skills/review-merge/SKILL.md:1-30`

## 動作概要

command specification と task.md Phase 3 を読み、再解釈せずに実行する。

## 重要な設計判断

command と skill に別々の workflow を持たせず仕様差分を防ぐ。実行環境固有のツール名は使わない。

## 統合ポイント

- source of truth: `components/commands/review-merge.md`, `components/commands/task.md`
- 配布: `install.sh` が `components/skills/*/` を `~/.codex/skills/` へ symlink する

## 注意事項・既知の制限

`/work` 経由では起動されない。approve かつ task.md Phase 3 の merge 条件を満たす場合以外は merge しない。
