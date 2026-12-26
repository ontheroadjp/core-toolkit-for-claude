# User Guide

**Core Toolkit for Claude** is a collection of command specifications, Codex skills, hooks, and templates for [Claude Code](https://claude.ai/code) and Codex CLI. It provides a structured AI-driven development workflow — from implementation through documentation sync, PR publication, issue triage, and review response.

## Skill

| Command | Purpose |
|---|---|
| `/work` | **Main entry point** for all development tasks. Gates → investigates → routes to patch flow or task flow automatically. |
| `/triage-issues` | Standalone workflow for reviewing open issues, classifying stale or unclear work, and preparing issues for `/work #N`. |
| `/new-issue` | Optional pre-`/work` entry point. Turns a rough idea into one or more well-formed GitHub issues, optionally with native `blocked_by` dependencies between them. Does not implement. |
| `/review-merge` | Single source of truth for single-shot, read-only PR review, CI/merge verification, squash merge, local `main` sync, and `/close-issue`. Used standalone (exits unmerged on `changes_requested` without editing/pushing) and by `/task` and `/task-manager` Phase 3. Not routed by `/work`. |
| `/close-issue` | Closes an issue and walks up its native parent chain when all sub-issues at each level are closed. |
| `/patch` | *(delegated by /work)* Lightweight fixes without documentation changes. Plan approval → PR → CI → squash merge, with an AI review only for larger or protected changes. |
| `/patch-merge` | Merges a small, unprotected patch PR after CI without an AI review. Also defines the CI, merge, and sync procedure shared with `/review-merge` and `/concept-maker`. |
| `/task` | Runs implementation after plan approval, syncs docs, and opens a Ready PR. |
| `/docs-sync` | Updates docs from the implementation diff before `/git-pr` opens a Ready PR. |
| `/init-docs` | Full re-observation and reconstruction of project design docs. Run when `/docs-sync` hits a HARD STOP. |

## The /work workflow {#work}

1. Validate all requested issues before making changes. A single eligible issue labeled `agenda` goes to `/mtg` for discussion.
2. Load project context once. An explicit implementation issue or a change that requires `docs/` updates goes to `/task`. A small request without an issue or docs changes goes to `/patch`.
3. Approve the plan before implementation. `/patch` opens a PR and squash merges it after CI, adding an AI review when the change is larger or touches protected files. `/task` syncs docs before opening a Ready PR, then the parent agent reviews it with a fresh sub-agent (up to three rounds), squash merges on approval, and updates local `main`.
4. For two or three issues, `/task-manager` handles each issue in input order and starts the next one after the previous merge. `/work` owns final workspace cleanup.

## Next Steps

- [Installation](./installation) — set up symlinks and hooks
- [Configuration](./configuration) — configure hooks and settings
