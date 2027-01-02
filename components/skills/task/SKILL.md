---
name: task
description: Run the implementation workflow via commands/task.md as the container worker that task-manager starts for an issue.
---

# Task Skill


When reading a toolkit `commands/<name>.md` referenced by this skill or its delegated workflows, use `.toolkit/commands/<name>.md`, relative to the target repository root. These are installed paths; do not read the target repository’s own `commands/` directory as the toolkit command root.

## Source Of Truth

`commands/task.md` is the single authoritative definition of the task workflow.

## Required Behavior

From the first read, request one bounded range per call, including with dedicated tools. For shell reads run `python3 -IB .toolkit/scripts/read-spec.py .toolkit/commands/task.md 0 16000` (adjust bytes below the tool limit). Replace 0 with each trailing NEXT offset until END. Never combine pages or bypass a failed or denied dedicated read.

1. Read `commands/task.md`.
2. Execute that workflow exactly as written.
3. Investigate the project yourself, return the issue-specific plan for approval, and continue as the same worker after approval.
4. Stop after the final commit and return the container handoff; never push, create a PR, or write to GitHub. Use `gh` only for the read-only investigation that `commands/task.md` allows.
5. Never rerun `/work` gates or take ownership of parent workspace cleanup or stash restoration. Never create, review, or merge the PR, or refresh local main (the parent does).
6. Do not reinterpret, simplify, or merge it with other workflows unless `commands/task.md` explicitly instructs you to do so.
7. If any instruction conflicts with your assumptions, follow `commands/task.md`.

## Scope Guard

- Do not edit `commands/task.md` from this skill.
- If the file is missing or unreadable, report that you cannot run task workflow until it is restored.
