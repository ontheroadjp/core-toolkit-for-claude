---
name: init-docs
description: Execute the repository init-docs workflow by loading and following commands/init-docs.md exactly. Use this when the user requests /init-docs behavior.
---

# Init-Docs Skill


When reading a toolkit `commands/<name>.md` referenced by this skill or its delegated workflows, use `.claude/commands/<name>.md` in Claude Code and `.codex/commands/<name>.md` in Codex CLI, relative to the target repository root. These are installed paths; do not read the target repository’s own `commands/` directory as the toolkit command root.

## Source Of Truth

`.codex/commands/init-docs.md` is the single authoritative definition of the init-docs workflow.

## Required Behavior

1. Read `commands/init-docs.md`.
2. Execute that workflow exactly as written.
3. Do not reinterpret, simplify, or merge it with other workflows unless `commands/init-docs.md` explicitly instructs you to do so.
4. If any instruction conflicts with your assumptions, follow `commands/init-docs.md`.

## Scope Guard

- Do not edit `commands/init-docs.md` from this skill.
- If the file is missing or unreadable, report that you cannot run init-docs workflow until it is restored.
