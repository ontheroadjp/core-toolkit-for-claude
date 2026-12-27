---
name: how
description: Explain how a subsystem works or where code should live, read-only, via commands/how.md. Use when the user requests /how or asks how something works, who owns it, or for a walkthrough before a change. Use why for motivation.
---

# How Skill


When reading a toolkit `commands/<name>.md` referenced by this skill or its delegated workflows, use `.claude/commands/<name>.md` in Claude Code and `.codex/commands/<name>.md` in Codex CLI, relative to the target repository root. These are installed paths; do not read the target repository’s own `commands/` directory as the toolkit command root.

## Source Of Truth

`commands/how.md` is the single authoritative definition of the how workflow.

## Required Behavior

1. Read `commands/how.md`.
2. Execute that workflow exactly as written.
3. Do not reinterpret, simplify, or merge it with other workflows unless `commands/how.md` explicitly instructs you to do so.
4. If any instruction conflicts with your assumptions, follow `commands/how.md`.

## Scope Guard

- Do not edit `commands/how.md` from this skill.
- If the file is missing or unreadable, report that you cannot run how workflow until it is restored.
- Stay read-only: do not change files, Git state, or GitHub. Route any change to `/work`.
