---
name: work-multi
description: Run /work inside an isolated git worktree for concurrent sessions via commands/work-multi.md.
---

# Work Multi Skill


When reading a toolkit `commands/<name>.md` referenced by this skill or its delegated workflows, use `.toolkit/commands/<name>.md`, relative to the target repository root. These are installed paths; do not read the target repository’s own `commands/` directory as the toolkit command root.

## Source Of Truth

`commands/work-multi.md` is the single authoritative definition of the worktree-isolated work workflow.

## Required Behavior

From the first read, request one bounded range per call, including with dedicated tools. For shell reads run `python3 -IB .toolkit/scripts/read-spec.py .toolkit/commands/work-multi.md 0 16000` (adjust bytes below the tool limit). Replace 0 with each trailing NEXT offset until END. Never combine pages or bypass a failed or denied dedicated read.

1. Read `commands/work-multi.md` separately from `commands/work.md` to keep each output within the tool limit.
2. Execute that workflow exactly as written.
3. Do not reinterpret, simplify, or merge it with other workflows unless `commands/work-multi.md` explicitly instructs you to do so.
4. If any instruction conflicts with your assumptions, follow `commands/work-multi.md`.

## Scope Guard

- Do not edit `commands/work-multi.md` from this skill.
- If the file is missing or unreadable, report that you cannot run the work-multi workflow until it is restored.
