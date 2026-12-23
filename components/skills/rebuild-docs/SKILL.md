---
name: rebuild-docs
description: Diagnose bloated or stale repository docs, clean up legacy artifacts with user approval while preserving L0, and re-normalize via commands/rebuild-docs.md when /rebuild-docs is requested.
---

# Rebuild-Docs Skill


When reading a toolkit `commands/<name>.md` referenced by this skill or its delegated workflows, use `.claude/commands/<name>.md` in Claude Code and `.codex/commands/<name>.md` in Codex CLI, relative to the target repository root. These are installed paths; do not read the target repository’s own `commands/` directory as the toolkit command root.

## Source Of Truth

`commands/rebuild-docs.md` is the single authoritative definition of the rebuild-docs workflow.

## Required Behavior

1. Read `commands/rebuild-docs.md`.
2. Execute that workflow exactly as written.
3. Do not reinterpret, simplify, or merge it with other workflows unless `commands/rebuild-docs.md` explicitly instructs you to do so.
4. If any instruction conflicts with your assumptions, follow `commands/rebuild-docs.md`.

## Scope Guard

- Do not edit `commands/rebuild-docs.md` from this skill.
- If the file is missing or unreadable, report that you cannot run the rebuild-docs workflow until it is restored.
- Never modify, delete, or move `docs/L0_concept/` files.
- Never delete, move, or edit files before presenting the Phase 2 plan and receiving explicit user approval.
