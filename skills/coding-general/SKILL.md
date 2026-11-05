---
name: coding-general
description: Apply language-agnostic coding principles to any implementation task. Use this when the user invokes /coding-general or asks to follow standard coding principles.
---

# Coding General Skill


When reading a toolkit `commands/<name>.md` referenced by this skill or its delegated workflows, use `.claude/commands/<name>.md` in Claude Code and `.codex/commands/<name>.md` in Codex CLI, relative to the target repository root. These are installed paths; do not read the target repository’s own `commands/` directory as the toolkit command root.

## Source Of Truth

`.codex/commands/coding-general.md` is the single authoritative definition of the coding principles.

## Required Behavior

1. Read `commands/coding-general.md`.
2. Apply those principles exactly as written to the current task.
3. Do not reinterpret, omit, or extend the principles unless `commands/coding-general.md` explicitly instructs you to do so.
4. If any instruction conflicts with your assumptions, follow `commands/coding-general.md`.

## Scope Guard

- Do not edit `commands/coding-general.md` from this skill.
- If the file is missing or unreadable, report that you cannot run the coding-general workflow until it is restored.
