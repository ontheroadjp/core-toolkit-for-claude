---
name: task-manager
description: Orchestrate container task workers only when commands/work.md routes an accepted invocation to commands/task-manager.md.
---

# Task Manager Skill


When reading a toolkit `commands/<name>.md` referenced by this skill or its delegated workflows, use `.toolkit/commands/<name>.md`, relative to the target repository root. These are installed paths; do not read the target repository’s own `commands/` directory as the toolkit command root.

## Source Of Truth

`commands/task-manager.md` is the single authoritative definition of the internal orchestrator.

## Required Behavior

From the first read, request one bounded range per call, including with dedicated tools. For shell reads run `python3 -IB .toolkit/scripts/read-spec.py .toolkit/commands/task-manager.md 0 16000` (adjust bytes below the tool limit). Replace 0 with each trailing NEXT offset until END. Never combine pages or bypass a failed or denied dedicated read.

1. Read `commands/task-manager.md` completely.
2. Execute it only with the complete accepted-issue handoff from `/work`: one to three issues, or one job without an issue number.
3. Use one implementing container worker per accepted issue, launched serially one at a time — the next worker starts only after the previous issue's PR is squash-merged. Workers stop after their commits and return a container handoff; the task-manager (as parent) pushes, creates the PR, and runs the review and merge. Workers branch in the shared working tree; create no per-issue worktree.
4. Require every worker to read and execute `commands/task.md` instead of reproducing its investigation and implementation rules.
5. Preserve the same worker conversation across plan approval, implementation, documentation, and validation when possible. Run every review or CI fix in a fresh worker conversation of the same agent, with the fixed handoff payload of `commands/task-manager.md`.
6. Keep plan approval independent per issue, and run the Ready PR review-and-merge loop (max 3 rounds, delegating single-shot review and squash merge to `commands/review-merge.md`) as the parent in fixed input order, following `commands/task-manager.md` Phase 3.
7. Return completion, failure, and remaining-worktree state to `/work`; never own parent workspace cleanup or stash restoration.
8. Always run workers in containers, following the container worker section of `commands/task-manager.md`. When a container cannot be used, stop with the reason; never use a sub-agent or the host instead, and never start `/work-host`. Always pass a `reviewer_agent` to `/review-merge` (`worker_agent` when `--agent` was explicitly specified; otherwise the reviewer chosen by `skills/second-opinion/SKILL.md`, or `agy` when none was chosen). For a job without an issue number, create the issue after plan approval. Pass `--agent <worker_agent>` on `start` and on every `resume`. Use `--approved` (writable repository) only to resume the implementer or to start a fix worker, and only after that job's plan is approved and verified; every other run is read-only. When `--agent` was explicitly specified (`worker_agent_explicit: true`), skip `second-opinion` and use `worker_agent` for planning, implementation, and PR review (in a fresh read-only review container and conversation). Otherwise, for a non-trivial plan, follow `skills/second-opinion/SKILL.md`: two read-only planning workers may run in parallel, while only one worker ever implements.
9. Do not reinterpret or duplicate the workflow.

## Scope Guard

- `/task-manager` is not a standalone implementation entry point. Without a valid `/work` handoff, direct the user to `/work #x #y` and stop.
- Do not expose `task-worker` as a standalone user command or skill.
- If the command file is missing or unreadable, report that the orchestration cannot run until it is restored.
