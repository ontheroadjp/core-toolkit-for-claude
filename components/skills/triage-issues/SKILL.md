---
name: triage-issues
description: Check open issues against the current code and docs, present up to five that are ready in implementation order, list issues that are no longer needed as separate close candidates, and close the approved ones, via commands/triage-issues.md. Use when the user requests /triage-issues or when work-multi-auto needs its candidates.
---

# Triage-Issues Skill


When reading a toolkit `commands/<name>.md` referenced by this skill or its delegated workflows, use `.claude/commands/<name>.md` in Claude Code and `.codex/commands/<name>.md` in Codex CLI, relative to the target repository root. These are installed paths; do not read the target repository’s own `commands/` directory as the toolkit command root.

## Source Of Truth

`commands/triage-issues.md` is the single authoritative definition of the triage-issues workflow.

## Required Behavior

1. Read `commands/triage-issues.md`.
2. Execute that workflow exactly as written.
3. Do not reinterpret, simplify, or merge it with other workflows unless `commands/triage-issues.md` explicitly instructs you to do so.
4. If any instruction conflicts with your assumptions, follow `commands/triage-issues.md`.

## Scope Guard

- Do not edit `commands/triage-issues.md` from this skill.
- If the file is missing or unreadable, report that you cannot run triage-issues workflow until it is restored.
- The only issue changes are the reason comment and the close of a presented close candidate, after the user approves it with "OK" or by number. A refusal or an unclear answer is not an approval.
- Do not implement issues from this skill.
