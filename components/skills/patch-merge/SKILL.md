---
name: patch-merge
description: Squash merge a small, unprotected patch PR after CI without an AI review via commands/patch-merge.md. Use when commands/patch.md selects this path or the user requests /patch-merge with a PR number or URL.
---

# Patch Merge Skill


When reading a toolkit `commands/<name>.md` referenced by this skill or its delegated workflows, use `.claude/commands/<name>.md` in Claude Code and `.codex/commands/<name>.md` in Codex CLI, relative to the target repository root. These are installed paths; do not read the target repository’s own `commands/` directory as the toolkit command root.

## Source Of Truth

`commands/patch-merge.md` is the single authoritative definition of the patch-merge workflow, the merge path selection, and the shared CI, squash merge, and local `main` sync procedure.

## Required Behavior

1. Read `commands/patch-merge.md`.
2. Execute that workflow exactly as written.
3. Run the selection and merge scripts extracted from the toolkit's `origin/main`, never the working tree copies.
4. Do not reinterpret, simplify, or merge it with other workflows unless `commands/patch-merge.md` explicitly instructs you to do so.
5. If any instruction conflicts with your assumptions, follow `commands/patch-merge.md`.

## Scope Guard

- Do not edit `commands/patch-merge.md` from this skill.
- If the file is missing or unreadable, report that you cannot run the patch-merge workflow until it is restored.
- Never merge a PR whose selected path is not `patch-merge`; report that it needs `/review-merge`.
