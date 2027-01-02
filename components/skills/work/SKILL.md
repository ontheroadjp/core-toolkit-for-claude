---
name: work
description: Run the unified single- or multi-issue repository work workflow via commands/work.md when /work is requested.
---

# Work Skill


When reading a toolkit `commands/<name>.md` referenced by this skill or its delegated workflows, use `.toolkit/commands/<name>.md`, relative to the target repository root. These are installed paths; do not read the target repository’s own `commands/` directory as the toolkit command root.

## Source Of Truth

`commands/work.md` is the single authoritative definition of the work workflow.

## Required Behavior

From the first read, request one bounded range per call, including with dedicated tools. For shell reads run `python3 -IB .toolkit/scripts/read-spec.py .toolkit/commands/work.md 0 16000` (adjust bytes below the tool limit). Replace 0 with each trailing NEXT offset until END. Never combine pages or bypass a failed or denied dedicated read.

1. Read `commands/work.md`.
2. Execute that workflow exactly as written.
3. Treat `/work` as the session owner and only implementation entry point for both single and multiple issue input.
4. Validate the complete issue input atomically before project-wide investigation or mutation.
5. Leave the project-wide investigation to the container worker, and preserve `/work` ownership of workspace cleanup and stash restoration.
6. Do not reinterpret, simplify, or merge it with other workflows unless `commands/work.md` explicitly instructs you to do so.
7. Always run workers and reviewers in a container. When a container cannot be used, stop with the reason; never switch to the host, and never start `/work-host` on your own.
8. Accept only `--agent <claude|codex|agy>` (default `claude`), which chooses the container worker, whichever agent runs `/work`, and pass it on as `worker_agent` together with `worker_agent_explicit` (when explicitly given, `/task-manager` skips `second-opinion` and uses that agent for planning, implementation, and PR review). Reject every other option, including the removed `--no-container`, before any work starts.
9. If any instruction conflicts with your assumptions, follow `commands/work.md`.

## Scope Guard

- Do not edit `commands/work.md` from this skill.
- If the file is missing or unreadable, report that you cannot run work workflow until it is restored.
