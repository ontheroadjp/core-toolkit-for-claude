---
name: work-multi-auto
description: Present the top five open issues through /triage-issues, let the user select one to three of them, implement the selection through /work-multi, and stop, via commands/work-multi-auto.md. Use when the user requests /work-multi-auto or asks to pick open issues to implement from a recommended order.
---

# Work Multi Auto Skill


When reading a toolkit `commands/<name>.md` referenced by this skill or its delegated workflows, use `.claude/commands/<name>.md` in Claude Code and `.codex/commands/<name>.md` in Codex CLI, relative to the target repository root. These are installed paths; do not read the target repository’s own `commands/` directory as the toolkit command root.

## Source Of Truth

`commands/work-multi-auto.md` is the single authoritative definition of the work-multi-auto workflow.

## Required Behavior

1. Read `commands/work-multi-auto.md`.
2. Execute that workflow exactly as written.
3. Do not reinterpret, simplify, or merge it with other workflows unless `commands/work-multi-auto.md` explicitly instructs you to do so.
4. If any instruction conflicts with your assumptions, follow `commands/work-multi-auto.md`.

## Scope Guard

- Do not edit `commands/work-multi-auto.md` from this skill.
- If the file is missing or unreadable, report that you cannot run work-multi-auto workflow until it is restored.
- Do not edit pull requests or repository files from this skill; `/work` and its delegates own every such change. The only issue change is closing approved close candidates through `commands/triage-issues.md`.
- Do not start before the user has selected one to three of the presented issues. The selection approves the run, so do not ask again whether to implement each issue. The plan approval inside `/work` stays mandatory.
