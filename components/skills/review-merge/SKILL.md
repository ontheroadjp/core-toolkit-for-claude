---
name: review-merge
description: Review an existing pull request with a fresh-context subagent using the task.md Phase 3 rules and squash merge it when approved. Use when the user requests /review-merge behavior with a PR number or URL.
---

# Review Merge Skill


When reading a toolkit `commands/<name>.md` referenced by this skill or its delegated workflows, use `.claude/commands/<name>.md` in Claude Code and `.codex/commands/<name>.md` in Codex CLI, relative to the target repository root. These are installed paths; do not read the target repository’s own `commands/` directory as the toolkit command root.

## Source Of Truth

`.codex/commands/review-merge.md` is the single authoritative definition of the standalone review-merge workflow. The review and merge rules themselves are defined in `commands/task.md` Phase 3, which that command requires you to read.

## Required Behavior

1. Read `commands/review-merge.md`, then read `commands/task.md` Phase 3 as it instructs.
2. Execute that workflow exactly as written.
3. Do not reinterpret, simplify, or merge it with other workflows unless `commands/review-merge.md` explicitly instructs you to do so.
4. If any instruction conflicts with your assumptions, follow `commands/review-merge.md` and `commands/task.md`.

## Scope Guard

- Do not edit `commands/review-merge.md` or `commands/task.md` from this skill.
- If either file is missing or unreadable, report that the review-merge workflow cannot run until it is restored.
- Do not route this workflow through `/work`.
- Do not merge unless the review verdict is approve and every task.md Phase 3 merge condition holds.
