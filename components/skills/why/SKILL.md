---
name: why
description: Explain why code or a decision is the way it is from commits, PRs, and other records, read-only, via commands/why.md. Use when the user requests /why or asks for design rationale, regression history, or the basis of a threshold. Use how for runtime behavior.
---

# Why Skill


When reading a toolkit `commands/<name>.md` referenced by this skill or its delegated workflows, use `.claude/commands/<name>.md` in Claude Code and `.codex/commands/<name>.md` in Codex CLI, relative to the target repository root. These are installed paths; do not read the target repository’s own `commands/` directory as the toolkit command root.

## Source Of Truth

`commands/why.md` is the single authoritative definition of the why workflow.

## Required Behavior

1. Read `commands/why.md`.
2. Execute that workflow exactly as written.
3. Do not reinterpret, simplify, or merge it with other workflows unless `commands/why.md` explicitly instructs you to do so.
4. If any instruction conflicts with your assumptions, follow `commands/why.md`.

## Scope Guard

- Do not edit `commands/why.md` from this skill.
- If the file is missing or unreadable, report that you cannot run why workflow until it is restored.
- Stay read-only: do not change files, Git state, or GitHub. Route any change to `/work`.
