# `components/skills/coding-nextjs/SKILL.md` specification

## 目的・役割

Codex向けの薄いwrapperとしてNext.js規約の依存順序を定義する。

## 動作の概要

general、JavaScript、TypeScript、React、Next.jsの順にcommandをReadする。

根拠: `components/skills/coding-nextjs/SKILL.md:1-21`

## 重要な設計判断

規約本文をskillへ複製せず`components/commands/coding-nextjs.md`をSource of Truthにする。

## 統合ポイント

`install.sh`のwildcardにより`~/.codex/skills/coding-nextjs/`へsymlinkされる。

## 注意事項・既知の制限

参照commandが欠ける場合は適用を中断する。

このスキルと委譲先が参照する toolkit の `commands/<name>.md` は、実行 agent に応じて `.claude/commands/<name>.md` または `.codex/commands/<name>.md` から読む。対象リポジトリ自身の `commands/` とは区別する。根拠: `components/skills/coding-nextjs/SKILL.md:8`。
