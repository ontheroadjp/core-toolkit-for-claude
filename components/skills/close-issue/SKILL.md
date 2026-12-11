---
name: close-issue
description: Close an issue and, when all sub-issues of its parent are closed, close the parent chain only after the parent's Done Criteria are checked and all met. Use when the user requests /close-issue behavior or when review-merge or task Phase 3 calls it after a merge.
---

# Close Issue Skill


When reading a toolkit `commands/<name>.md` referenced by this skill or its delegated workflows, use `.claude/commands/<name>.md` in Claude Code and `.codex/commands/<name>.md` in Codex CLI, relative to the target repository root. These are installed paths; do not read the target repository’s own `commands/` directory as the toolkit command root.

## Source Of Truth

`commands/close-issue.md` is the single authoritative definition of the close-issue workflow.

## Required Behavior

1. Read `commands/close-issue.md`.
2. Execute that workflow exactly as written.
3. Do not reinterpret, simplify, or merge it with other workflows.

## Scope Guard

- Do not edit `commands/close-issue.md` from this skill.
- If the command file is missing or unreadable, report that the close-issue workflow cannot run until it is restored.
- Do not route this workflow through `/work`.
- Do not ask for confirmation before closing a parent whose Done Criteria are all met; hold the parent and report when any criterion is unmet, undeterminable, or missing. Parent issue numbers are pre-approved by the caller plan as `tool:gh_issue_write:<number>`; do not close an issue outside that approved set, and report its number instead.
