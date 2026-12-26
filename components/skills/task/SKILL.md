---
name: task
description: Run the shared ordinary or delegated task workflow via commands/task.md when a parent workflow delegates an issue.
---

# Task Skill


When reading a toolkit `commands/<name>.md` referenced by this skill or its delegated workflows, use `.claude/commands/<name>.md` in Claude Code and `.codex/commands/<name>.md` in Codex CLI, relative to the target repository root. These are installed paths; do not read the target repository’s own `commands/` directory as the toolkit command root.

## Source Of Truth

`commands/task.md` is the single authoritative definition of the task workflow.

## Required Behavior

1. Read `commands/task.md`.
2. Execute that workflow exactly as written.
3. In delegated worker mode, reuse the project-wide context from `/work`, return the issue-specific plan for approval, and continue as the same worker through Ready PR creation, then return the handoff and wait. In ordinary mode, after Ready PR creation run Phase 3 (sub-agent review, merge, local main refresh) yourself.
4. In container worker mode, investigate the project yourself, choose between `/patch` and `/task` when the payload has no issue, stop after the final commit, and return the container handoff; never push or use GitHub.
5. Never rerun `/work` gates or take ownership of parent workspace cleanup or stash restoration. In delegated worker mode, never merge the Ready PR, launch its review, or refresh local main (the parent does). In ordinary mode, run the Phase 3 review and merge yourself as `commands/task.md` specifies.
6. Do not reinterpret, simplify, or merge it with other workflows unless `commands/task.md` explicitly instructs you to do so.
7. If any instruction conflicts with your assumptions, follow `commands/task.md`.

## Scope Guard

- Do not edit `commands/task.md` from this skill.
- If the file is missing or unreadable, report that you cannot run task workflow until it is restored.
