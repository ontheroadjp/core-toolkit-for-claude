---
name: work-backlog
description: Pick the open issues that are ready, order them by priority and dependencies, and implement them in batches of up to three through /work-multi, via commands/work-backlog.md. Use when the user requests /work-backlog or asks to work through the open issues in a recommended order.
---

# Work Backlog Skill


When reading a toolkit `commands/<name>.md` referenced by this skill or its delegated workflows, use `.claude/commands/<name>.md` in Claude Code and `.codex/commands/<name>.md` in Codex CLI, relative to the target repository root. These are installed paths; do not read the target repository’s own `commands/` directory as the toolkit command root.

## Source Of Truth

`commands/work-backlog.md` is the single authoritative definition of the work-backlog workflow.

## Required Behavior

1. Read `commands/work-backlog.md`.
2. Execute that workflow exactly as written.
3. Do not reinterpret, simplify, or merge it with other workflows unless `commands/work-backlog.md` explicitly instructs you to do so.
4. If any instruction conflicts with your assumptions, follow `commands/work-backlog.md`.

## Scope Guard

- Do not edit `commands/work-backlog.md` from this skill.
- If the file is missing or unreadable, report that you cannot run work-backlog workflow until it is restored.
- Do not edit issues, pull requests, or repository files from this skill; `/work` and its delegates own every such change.
- Do not ask whether to implement a listed issue. The plan approval inside `/work` stays mandatory.
