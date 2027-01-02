---
name: review-merge
description: Run a single-shot, read-only pull request review by the agent that the caller names or, by default, Antigravity CLI (agy) with fresh-context subagent fallback in standalone runs, in a read-only container unless a standalone run is given --no-container, and squash merge it when approved, following commands/review-merge.md. Use when the user requests /review-merge behavior with a PR number or URL, or when task-manager Phase 3 invokes it.
---

# Review Merge Skill


When reading a toolkit `commands/<name>.md` referenced by this skill or its delegated workflows, use `.toolkit/commands/<name>.md`, relative to the target repository root. These are installed paths; do not read the target repository’s own `commands/` directory as the toolkit command root.

## Source Of Truth

`commands/review-merge.md` (installed at `.toolkit/commands/review-merge.md`) is the single authoritative definition of the single-shot PR review, verdict validation, CI/merge verification, squash merge, local `main` sync, and `close-issue` invocation workflow.

## Required Behavior

From the first read, request one bounded range per call, including with dedicated tools. For shell reads run `python3 -IB .toolkit/scripts/read-spec.py .toolkit/commands/review-merge.md 0 16000` (adjust bytes below the tool limit). Replace 0 with each trailing NEXT offset until END. Never combine pages or bypass a failed or denied dedicated read.

1. Read `commands/review-merge.md` completely.
2. Execute that workflow exactly as written as a single-shot review-or-merge operation.
3. Never edit source code, commit, push, or run a fix retry loop in any mode (including standalone); on `changes_requested` or `ci_failed`, report findings/failure and exit unmerged (or return the structured output to the caller).
4. Do not reinterpret, simplify, or merge it with other workflows unless `commands/review-merge.md` explicitly instructs you to do so.
5. Run the primary reviewer in the read-only container unless the user gave `--no-container` to a standalone run. A call from task-manager always uses the container. If the container cannot be used, stop with the guidance from the command; never switch to another agent, the host or a sub-agent on your own. Start every review as a new conversation with the `reviewer_agent` from the caller; never resume a planning, implementation, or earlier review conversation.
6. If any instruction conflicts with your assumptions, follow `commands/review-merge.md`.

## Scope Guard

- Do not edit `commands/review-merge.md` from this skill.
- If `commands/review-merge.md` is missing or unreadable, report that the review-merge workflow cannot run until it is restored.
- Do not route this workflow through `/work`.
- Do not merge unless the review verdict is approve and every `commands/review-merge.md` merge condition holds.
