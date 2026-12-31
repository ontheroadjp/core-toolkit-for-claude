---
name: second-opinion
description: Collect independent plans for one task from two other agents, compare them, and synthesize one final plan. Use when task-manager plans a non-trivial task with container workers, before the plan is shown to the user.
---

# Second Opinion

Two agents plan the same task without seeing each other. The parent judges, picks one plan as the base, and grafts only the valuable points of the other. The user then checks the goal instead of hunting for design flaws.

This skill owns when to run, whom to ask, how to compare, and what to record. `commands/task-manager.md` owns the workers, the approval, and the delivery. When reading a toolkit asset, use its installed path: `.claude/commands/<name>.md` in Claude Code and `.codex/commands/<name>.md` in Codex CLI and Antigravity CLI, with `principles/` next to `commands/`.

## Decide Whether To Run

- Always skip when `--agent` was explicitly specified (`worker_agent_explicit: true`). Plan and implement with `worker_agent` alone and record the reason (`Not run: --agent <worker_agent> was explicitly specified`). `commands/task-manager.md` also assigns `worker_agent` as `reviewer_agent` in a fresh read-only review container and conversation, without invoking any third agent.
- Otherwise (`--agent` not specified), judge from the issue text alone; do not investigate the code for this decision. Skip only when one approach is clearly reasonable and no contract, boundary, or data shape changes.

When in doubt (with `--agent` not specified), run it. After a skip, plan with `worker_agent` alone and record the reason.

## Choose Two Candidates

This section applies only when `--agent` was not specified.

| Candidates | Implementer after approval | Reviewer of the PR |
|---|---|---|
| The two of `claude`, `codex`, `agy` that are not the parent | The agent whose plan is the base | The other candidate |

The reviewer is always the candidate that does not implement, also after a replacement below. It reviews in a new container and a new conversation: never resume its planning conversation, and do not tell it that it wrote a plan. Name no reviewer when there is only one plan or both plans came from the same agent; `commands/task-manager.md` then uses `agy`.

If a candidate cannot start or fails, do not stop the task. Replace it in this order, and tell the user about the replacement in one line:

1. An agent not used yet, including a new conversation of the parent's own CLI.
2. A new conversation of an agent that works. The same agent cannot run twice at once, so wait for its first run.

With only one plan, continue with it and record why. With none, follow the failure rules of `commands/task-manager.md`.

## Dispatch Independently

- Start both at the same time with `container-worker.sh start`, which mounts the repository read-only. Never pass `--approved` before the user approves.
- Give both the same worker payload; only `Command root` differs. Do not mention the other candidate, the comparison, or your own view of the solution.
- If a candidate asks a question, relay it to the user and give the same answer to both.
- Record the agent and `session_id` of each answer. Wait for both before comparing.

## Compare

Read `principles/INDEX.md` and, in full, the principles that apply to the task. Judge both plans on the same four criteria, not on length, tone, or which agent wrote them:

1. **Goal fit and factual grounding**: it meets every Done Criterion, and its claims about the code are true.
2. **Simplicity and maintainability**: the smallest coherent change, with no speculative layers.
3. **Risks, boundaries, and edge cases**: failures, permissions, and side effects are handled.
4. **Concrete verifiability**: each Done Criterion has a check that would fail if the work were wrong.

Where the plans contradict each other on a fact, read only the code or docs that settle it. Agreement between the plans is not proof.

## Pick And Graft

1. Pick the plan that is the stronger coherent whole as the base. Do not average the two.
2. Graft a point from the other plan only if it fixes a gap or clearly improves a criterion, and fits the base design. Usually this is a few points or none.
3. Write the final plan: the complete internal plan of the base with the grafts worked into every affected item, including the Done Criteria, file lists, tests, and task list. It must stand alone, without references to the two source plans.
4. Ask the user only about a policy or product tradeoff that the code, docs, and principles cannot settle, with your recommendation. Settle everything else yourself.

Show the user only the summary of the final plan, in the format of `commands/task.md`. Do not show the two plans or the comparison unless asked. If either plan recommends pausing for an upstream fix, check its evidence and keep the recommendation when it holds.

Keep every environment or installation warning that either candidate reports, such as a missing playbook, principle, or `INDEX.md` that needs `install.sh` to be run again, regardless of which plan is the base. Check it read-only where you can, including which environment is affected (`.claude` or `.codex`). Merge duplicates, drop a warning only when it is proven wrong, and mark it as unconfirmed when you cannot check it. Put each remaining warning in the final plan and in the user-facing summary as work for the user, and report it again at the end through `manual_recovery` of `commands/task-manager.md`. When none remains, add no entry. Do not run `install.sh` yourself.

Send later change requests only to the implementer's conversation. Do not run both candidates again.

## Record

Fill in `## Plan Second Opinion` from `templates/pr.md` and pass it to the implementer together with the final plan. Keep the reason to one line of fact, and include no personal or secret data. If the comparison did not take place, write only the `Not run:` line.
