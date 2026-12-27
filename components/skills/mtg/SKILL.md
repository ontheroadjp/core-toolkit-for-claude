---
name: mtg
description: Facilitate a human-led discussion for an agenda-labeled GitHub issue. Use when /work delegates an agenda issue or the user requests /mtg behavior.
---

# Mtg Skill


When reading a toolkit `commands/<name>.md` referenced by this skill or its delegated workflows, use `.claude/commands/<name>.md` in Claude Code and `.codex/commands/<name>.md` in Codex CLI, relative to the target repository root. These are installed paths; do not read the target repository’s own `commands/` directory as the toolkit command root.

## Source Of Truth

`commands/mtg.md` is the single authoritative definition of the mtg workflow.

## Required Behavior

1. Read `commands/mtg.md` completely with the dedicated file-reading tool (such as `Read`), not shell `cat`/`sed`/`head`.
2. Execute that workflow exactly as written.
3. Do not reinterpret, simplify, or merge it with other workflows unless `commands/mtg.md` explicitly instructs you to do so.
4. If any instruction conflicts with your assumptions, follow `commands/mtg.md`.
5. Read other repository files the same way. Do not concatenate large files or `gh issue view` output into a single shell command; if output is truncated, read the rest before continuing.

## Scope Guard

- Do not edit `commands/mtg.md` from this skill.
- If the file is missing or unreadable, report that the mtg workflow cannot run until it is restored.
- Do not start `/new-issue` unless the user explicitly instructs it.
- Do not end or close an agenda unless the user explicitly declares close.
