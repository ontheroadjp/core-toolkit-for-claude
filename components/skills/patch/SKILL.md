---
name: patch
description: Run the lightweight no-docs-change patch flow via commands/patch.md when /patch is requested.
---

# Patch Skill


When reading a toolkit `commands/<name>.md` referenced by this skill or its delegated workflows, use `.claude/commands/<name>.md` in Claude Code and `.codex/commands/<name>.md` in Codex CLI, relative to the target repository root. These are installed paths; do not read the target repository’s own `commands/` directory as the toolkit command root.

## Source Of Truth

`commands/patch.md` is the single authoritative definition of the patch workflow.

## Required Behavior

1. Read `commands/patch.md`.
2. Execute that workflow exactly as written.
3. In a container worker, stop after the commits and return the container handoff defined in `commands/task.md`; the task-manager continues from the merge path decision.
4. Do not reinterpret, simplify, or merge it with other workflows unless `commands/patch.md` explicitly instructs you to do so.
5. If any instruction conflicts with your assumptions, follow `commands/patch.md`.

## Scope Guard

- Do not edit `commands/patch.md` from this skill.
- If the file is missing or unreadable, report that you cannot run patch workflow until it is restored.
