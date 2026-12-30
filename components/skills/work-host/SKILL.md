---
name: work-host
description: Implement exactly one GitHub issue entirely on the host, from eligibility check to merge and close, via commands/work-host.md. Recovery route for when Docker or the normal workflow is unusable, or for repairing the toolkit itself. Use only when the user explicitly requests /work-host with one issue number; never choose it on your own.
---

# Work Host Skill


When reading a toolkit `commands/<name>.md` referenced by this skill or its delegated workflows, use `.claude/commands/<name>.md` in Claude Code and `.codex/commands/<name>.md` in Codex CLI, relative to the target repository root. These are installed paths; do not read the target repository’s own `commands/` directory as the toolkit command root. Once `commands/work-host.md` has pinned the toolkit, read every toolkit file from the pinned copy instead.

## Source Of Truth

`commands/work-host.md` is the single authoritative definition of the work-host workflow.

## Required Behavior

1. Read `commands/work-host.md`.
2. Execute that workflow exactly as written.
3. Start only on an explicit user request that names exactly one issue as `#<number>`. Accept no options.
4. Do not reinterpret, simplify, or merge it with other workflows unless `commands/work-host.md` explicitly instructs you to do so.
5. If any instruction conflicts with your assumptions, follow `commands/work-host.md`.

## Scope Guard

- Do not edit `commands/work-host.md` from this skill, except when the approved plan of the issue names that file.
- If the file is missing or unreadable, report that you cannot run work-host workflow until it is restored.
