# User Guide

**Core Toolkit for Claude** is a collection of command specifications, Codex skills, hooks, and templates for [Claude Code](https://claude.ai/code) and Codex CLI. It provides a structured AI-driven development workflow — from implementation through documentation sync, PR publication, issue triage, and review response.

## Skill

| Command | Purpose |
|---|---|
| `/work` | **Main entry point** for all development tasks. Gates → investigates → runs the task flow. Given a parent issue, it implements the open sub-issues one by one, with your approval for each plan, and delivers them in a single PR that keeps one commit per sub-issue. |
| `/work-multi` | Runs the same workflow as `/work` in its own Git worktree, so that several sessions can work on one repository at the same time. |
| `/mtg` | Human-led discussion of an issue labeled `agenda`. Posts the minutes to the issue when you end the meeting. Does not implement. |
| `/work-multi-auto` | Shows the top five issues from `/triage-issues`, lets you select one to three of them, implements your selection through `/work-multi`, and stops. You still approve each plan. |
| `/work-host` | Recovery route for one issue: `/work-host #123`. Runs everything on the host without Docker, from the eligibility check to merge and close. Use it when the usual route does not work or when the toolkit itself needs repair. It starts only when you call it, takes no options, and still needs your plan approval. |
| `/triage-issues` | Checks open issues against the current code and docs, and shows up to five that are ready, in implementation order. Issues that are no longer needed are listed separately with the evidence, and only the ones you approve are closed. It does not implement anything. |
| `/how` | Explains how something works, or where new code should live, by reading the current code. Changes nothing. |
| `/why` | Explains why something is the way it is, citing commits, PRs, and other records. Marks inferences and says when the record has no answer. Changes nothing. |
| `/new-issue` | Optional pre-`/work` entry point. Turns a rough idea into one or more well-formed GitHub issues, optionally with native `blocked_by` dependencies between them. Does not implement. |
| `/review-merge` | Reviews a PR once without editing it, then checks CI, squash merges it, syncs local `main`, and calls `/close-issue`. The reviewer runs in a read-only container by default. When two agents planned the work, the one that did not implement it reviews the PR; otherwise Antigravity CLI (`agy`) does. If the container cannot be used, the command stops with instructions. When you call it yourself with `--no-container`, `agy` runs on the host, and a fresh sub-agent takes over when it is unavailable. If changes are requested, a standalone run ends without merging. `/task-manager` also uses it, always in a container, but `/work` does not route to it. |
| `/close-issue` | Closes an issue. When all sub-issues of its parent are closed, it checks the parent's Done Criteria and closes the parent only if every item is met. It then repeats the check for the next parent up. |
| `/task` | The only implementation flow, whatever the size of the change. The container worker runs it: chooses the [playbooks and principles](/developer/#playbooks-and-principles), plans, implements after your approval, and syncs docs. |
| `/docs-sync` | Updates docs from the implementation diff before `/git-pr` opens a Ready PR. |
| `/init-docs` | Full re-observation and reconstruction of project design docs. Run when `/docs-sync` hits a HARD STOP. |
| `/rebuild-docs` | Diagnoses bloated or outdated `docs/`, cleans them up after your approval, and rebuilds them with `/init-docs`. Never changes `docs/L0_concept/`. |
| `/concept-maker` | Adds candidates that you approve to the concept and policy documents in `docs/L0_concept/`, then delivers the change through a PR. |
| `skill-improvement` | Analyzes local Claude Code or Codex logs for one skill (for example, `skill-improvement work`), proposes improvements, and implements the ones you approve through `/work`. |
| `/coding-general`, `/coding-py`, `/coding-js`, `/coding-ts`, `/coding-sh`, `/coding-react`, `/coding-nextjs` | Coding conventions for each language or framework. `/task` applies the matching ones before it changes source code. |

## The /work workflow {#work}

1. Validate all requested issues before making changes. A single eligible issue labeled `agenda` goes to `/mtg` for discussion.
2. Hand the work to `/task-manager`, which starts a container worker that investigates and plans with `/task`. Without an issue number, the issue is created after you approve the plan.
3. Approve the plan before implementation. The worker implements and syncs docs. The parent agent then opens a Ready PR, runs `/review-merge` (up to three rounds), squash merges on approval, and updates local `main`.
4. Two or three issues are handled in input order, each starting after the previous merge. `/work` owns final workspace cleanup.

## Run the worker in a container {#container}

`/work`, `/work-multi`, and `/work-multi-auto` always run the implementation worker inside a Docker container. It is Claude Code by default; `--agent codex` or `--agent agy` selects another one. The worker can change the target repository but cannot see the rest of your home directory. Pushing, opening the PR, and merge stay on the host. The `/review-merge` reviewer also runs in a container, with the repository read-only and no GitHub credentials. Outbound network access is not restricted.

The worker gets a GitHub token so that it can read PRs and issues while it investigates. Set `CLAUDE_CODE_KIT_GH_READONLY_TOKEN` to a read-only personal access token in the environment that runs `/work`. Without it, the worker gets the token of the host's `gh` login, with all of its permissions; the worker is told not to write to GitHub, but nothing enforces that. If neither is available, the worker runs without GitHub access.

```text
/work #123
/work --agent codex #123
```

- Pass one to three issue numbers, or none to describe a single piece of work. Without a number, the issue is created after you approve the plan.
- Docker and `jq` are required, and [the project installer](./installation) must have been run in the repository.
- Worktrees created by `/work-multi` are supported.
- If the container cannot be used, `/work` stops and tells you why. It never switches to the host. The `--no-container` option was removed from these commands and is rejected before any work starts.
- To repair the toolkit when Docker does not work, call `/work-host` yourself.

Set it up once from the target repository. `login` needs an interactive terminal.

```bash
bash .claude/scripts/container-worker.sh build
bash .claude/scripts/container-worker.sh login
bash .claude/scripts/container-worker.sh build --agent agy
bash .claude/scripts/container-worker.sh login --agent agy
```

The `--agent agy` commands prepare the default `/review-merge` reviewer. If Codex CLI also plans or reviews, run both commands with `--agent codex` too. Each login is stored in a Docker volume, separately from the login on the host. Run `build` again to update Claude Code in the image, or when a toolkit update changes the Dockerfile.

If a run reports that its container was left behind, remove it:

```bash
bash .claude/scripts/container-worker.sh stop
```

## Next Steps

- [Installation](./installation) — set up symlinks and hooks
- [Configuration](./configuration) — configure hooks and settings
