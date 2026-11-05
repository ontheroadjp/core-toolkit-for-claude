---
name: coding-nextjs
description: Next.js固有の汎用規約とアンチパターンをTypeScript・React規約に重ねて適用する。Next.js実装規約を求められたときに使用する。
---

# Next.js Coding Skill


When reading a toolkit `commands/<name>.md` referenced by this skill or its delegated workflows, use `.claude/commands/<name>.md` in Claude Code and `.codex/commands/<name>.md` in Codex CLI, relative to the target repository root. These are installed paths; do not read the target repository’s own `commands/` directory as the toolkit command root.

## Source Of Truth

`commands/coding-nextjs.md` がNext.jsコーディング規約の唯一の定義元。

## Required Behavior

1. `commands/coding-general.md`、`commands/coding-js.md`、`commands/coding-ts.md`をReadする。
2. `commands/coding-react.md`をReadする。
3. `commands/coding-nextjs.md`をReadし、Next.js固有ルールを重ねる。

## Scope Guard

- このskillから参照先commandを編集しない。
- 必要なファイルが読めない場合は、復元されるまで適用できない旨を報告する。
