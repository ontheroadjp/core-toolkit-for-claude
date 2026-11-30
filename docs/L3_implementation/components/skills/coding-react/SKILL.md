# `components/skills/coding-react/SKILL.md` specification

## 目的・役割

Codex向けの薄いwrapperとしてReact規約の依存順序を定義する。

## 動作の概要

general、JavaScript、必要ならTypeScript、Reactの順にcommandをReadする。

根拠: `components/skills/coding-react/SKILL.md:1-22`

## 重要な設計判断

規約本文をskillへ複製せず`components/commands/coding-react.md`をSource of Truthにする。

## 統合ポイント

`install.sh`のwildcardにより`~/.codex/skills/coding-react/`へsymlinkされる。

## 注意事項・既知の制限

参照commandが欠ける場合は適用を中断する。

このスキルと委譲先が参照する toolkit の `commands/<name>.md` は、実行 agent に応じて `.claude/commands/<name>.md` または `.codex/commands/<name>.md` から読む。対象リポジトリ自身の `commands/` とは区別する。根拠: `components/skills/coding-react/SKILL.md:8`。
