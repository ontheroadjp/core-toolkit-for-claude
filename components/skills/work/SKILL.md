---
name: work
description: Run the unified single- or multi-issue repository work workflow via commands/work.md when /work is requested.
---

# Work Skill


When reading a toolkit `commands/<name>.md` referenced by this skill or its delegated workflows, use `.claude/commands/<name>.md` in Claude Code and `.codex/commands/<name>.md` in Codex CLI, relative to the target repository root. These are installed paths; do not read the target repository’s own `commands/` directory as the toolkit command root.

## Source Of Truth

`commands/work.md` is the single authoritative definition of the work workflow.

## Required Behavior

1. Read `commands/work.md`.
2. Execute that workflow exactly as written.
3. Treat `/work` as the session owner and only implementation entry point for both single and multiple issue input.
4. Validate the complete issue input atomically before project-wide investigation or mutation.
5. Pass the complete project-wide context to delegated workflows and preserve `/work` ownership of workspace cleanup and stash restoration.
6. Do not reinterpret, simplify, or merge it with other workflows unless `commands/work.md` explicitly instructs you to do so.
7. Run workers in a container by default and on the host only when the input contains `--no-container`, as defined in `commands/work.md`; never fall back to the host silently (when a container cannot be used, including in `.claude/worktrees/`, stop and direct the user to re-run with `--no-container`).
8. Accept `--agent <claude|codex|agy>` (default `claude`) to choose the container worker, whichever agent runs `/work`. Reject it together with `--no-container`, and pass it on as `worker_agent`.
9. If any instruction conflicts with your assumptions, follow `commands/work.md`.

## Scope Guard

- Do not edit `commands/work.md` from this skill.
- If the file is missing or unreadable, report that you cannot run work workflow until it is restored.
