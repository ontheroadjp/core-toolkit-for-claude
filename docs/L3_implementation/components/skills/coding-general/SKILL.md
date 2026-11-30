# components/skills/coding-general/SKILL.md

## 目的・役割

`coding-general` スキルの指示と対応するコマンド仕様を結び付ける。

## 動作と統合

このスキルと委譲先が参照する toolkit の `commands/<name>.md` は、実行 agent に応じて `.claude/commands/<name>.md` または `.codex/commands/<name>.md` から読む。対象リポジトリ自身の `commands/` とは区別する。根拠: `components/skills/coding-general/SKILL.md:8`。 スキルの実行手順と制約は `components/skills/coding-general/SKILL.md` に定義する。
