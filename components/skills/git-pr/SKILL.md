---
name: git-pr
description: Push the work branch and open a Ready PR via commands/git-pr.md when /git-pr is requested or when task, patch, or concept-maker reaches its PR creation step.
---

# Git PR Skill


When reading a toolkit `commands/<name>.md` referenced by this skill or its delegated workflows, use `.claude/commands/<name>.md` in Claude Code and `.codex/commands/<name>.md` in Codex CLI, relative to the target repository root. These are installed paths; do not read the target repository’s own `commands/` directory as the toolkit command root.

## Source Of Truth

`commands/git-pr.md` is the single authoritative definition of the git-pr workflow.

## Required Behavior

1. Read `commands/git-pr.md`.
2. Execute that workflow exactly as written.
3. Do not reinterpret, simplify, or merge it with other workflows unless `commands/git-pr.md` explicitly instructs you to do so.
4. If any instruction conflicts with your assumptions, follow `commands/git-pr.md`.

## Scope Guard

- Do not edit `commands/git-pr.md` from this skill.
- If the file is missing or unreadable, report that you cannot run git-pr workflow until it is restored.
