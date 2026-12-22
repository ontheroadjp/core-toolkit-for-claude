---
name: git-commit
description: Create Conventional Commits via commands/git-commit.md when /git-commit is requested.
---

# Git Commit Skill


When reading a toolkit `commands/<name>.md` referenced by this skill or its delegated workflows, use `.claude/commands/<name>.md` in Claude Code and `.codex/commands/<name>.md` in Codex CLI, relative to the target repository root. These are installed paths; do not read the target repository’s own `commands/` directory as the toolkit command root.

## Source Of Truth

`commands/git-commit.md` is the single authoritative definition of the git-commit workflow.

## Required Behavior

1. Read `commands/git-commit.md`.
2. Execute that workflow exactly as written.
3. Do not reinterpret, simplify, or merge it with other workflows unless `commands/git-commit.md` explicitly instructs you to do so.
4. If any instruction conflicts with your assumptions, follow `commands/git-commit.md`.

## Scope Guard

- Do not edit `commands/git-commit.md` from this skill.
- If the file is missing or unreadable, report that you cannot run git-commit workflow until it is restored.
