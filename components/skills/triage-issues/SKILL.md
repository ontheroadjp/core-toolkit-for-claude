---
name: triage-issues
description: Check open issues, rank up to five candidates including parents, suggest PR bundles and list close candidates via commands/triage-issues.md. Use for /triage-issues and work-multi-auto.
---

# Triage-Issues Skill


When reading a toolkit `commands/<name>.md` referenced by this skill or its delegated workflows, use `.toolkit/commands/<name>.md`, relative to the target repository root. These are installed paths; do not read the target repository’s own `commands/` directory as the toolkit command root.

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
- Only comment on and close approved close candidates. Create a PR bundle and link native children only on an explicit request. "OK" alone never creates a bundle.
- Do not implement issues from this skill.
