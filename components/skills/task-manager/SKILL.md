---
name: task-manager
description: Orchestrate delegated task workers only when commands/work.md routes an accepted multi-issue invocation to commands/task-manager.md.
---

# Task Manager Skill


When reading a toolkit `commands/<name>.md` referenced by this skill or its delegated workflows, use `.claude/commands/<name>.md` in Claude Code and `.codex/commands/<name>.md` in Codex CLI, relative to the target repository root. These are installed paths; do not read the target repository’s own `commands/` directory as the toolkit command root.

## Source Of Truth

`commands/task-manager.md` is the single authoritative definition of the internal multi-issue orchestrator.

## Required Behavior

1. Read `commands/task-manager.md` completely.
2. Execute it only with the complete accepted-issue and project-context handoff from `/work`.
3. Use one real delegated `task-worker` sub-agent per accepted issue (batch of two or three), launched serially one at a time — the next worker starts only after the previous issue's PR is squash-merged — without model overrides. Workers return a Ready PR handoff only; the task-manager (as parent) runs the sub-agent review and merge. Workers branch in the shared working tree; create no per-issue worktree.
4. Require every worker to read and execute delegated worker mode in `commands/task.md` instead of reproducing task investigation and delivery rules.
5. Preserve the same worker across plan approval, implementation, documentation, validation, and Ready PR creation when possible.
6. Keep plan approval independent per issue, and run the Ready PR review-and-merge loop (max 3 rounds, delegating single-shot review and squash merge to `commands/review-merge.md`) as the parent in fixed input order, following `commands/task-manager.md` Phase 3.
7. Return completion, failure, and remaining-worktree state to `/work`; never own parent workspace cleanup or stash restoration.
8. With `worker_runtime: container` (the default), accept one to three issues, or one job without an issue number, and follow the container worker section of `commands/task-manager.md` instead of launching a sub-agent: the worker stops after its commits, and the task-manager pushes and creates the PR. For a job without an issue number, create the issue after plan approval. Pass `--agent <worker_agent>` on `start` and on every `resume`. Resume with `--approved` (writable repository) only after that job's plan is approved and verified; every other run is read-only. For a non-trivial plan, follow `skills/second-opinion/SKILL.md`: two read-only planning workers may run in parallel, while only one worker ever implements.
9. Do not reinterpret or duplicate the workflow.

## Scope Guard

- `/task-manager` is not a standalone implementation entry point. Without a valid `/work` handoff, direct the user to `/work #x #y` and stop.
- Do not expose `task-worker` as a standalone user command or skill.
- If the command file is missing or unreadable, report that multi-issue orchestration cannot run until it is restored.
