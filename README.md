# core-toolkit-for-claude

A structured AI-driven development workflow toolkit for Claude Code and Codex CLI. It packages slash-command specifications, Codex skills, Claude/Codex hook scripts, shared templates, playbooks and design principles, and a VitePress documentation site.

It is not a collection of prompts alone. The toolkit normalizes heterogeneous repositories into a common Repository Model, uses agreed work contracts and implementation-ready Issues as durable units of development, fixes repeatable workflow boundaries, and leaves contextual problem solving to the agent.

Its core design is:

**Repository Normalization + Issue-driven Development + Deterministic Workflow + Agentic Judgment**

## What this toolkit does

Repositories differ in structure, documentation, tooling, test commands, architecture, and conventions. Rediscovering all of that for every task wastes tokens and time, introduces execution variance, and makes important context easier to miss.

The toolkit builds an AI-oriented information model containing repository structure, development and verification methods, design intent, implementation references, and evidence-backed investigation paths. It then keeps that model aligned with implementation changes.

The toolkit does not aim to maximize agent autonomy. It deliberately fixes the structures, gates, artifacts, and approval points that make continuous development reproducible, while leaving investigation, planning, implementation choices, trade-offs, test design, and exceptional handling to the agent where contextual reasoning adds value.

## Core Design

### Three things are deliberately fixed

The workflow is built around three stable control points:

1. **Documentation structure** — repository knowledge is normalized into a common model and kept aligned with implementation.
2. **Implementation work contracts** — purpose, constraints, scope, and completion conditions are agreed and normally represented by implementation-ready Issues.
3. **Implementation workflow** — required gates, procedure order, artifacts, and human approval points are defined by the repository rather than left to per-session discretion.

Within those structures, the agent retains authority to investigate, identify change targets, formulate plans, compare approaches, evaluate trade-offs, implement, select verification methods, and handle exceptional situations.

In short: **the repository defines the workflow; the agent designs the solution; humans retain direction and approval.**

### Repository Normalization

Generated documentation is both human-facing documentation and an AI working substrate. It reduces repeated discovery and provides short, evidence-backed paths into implementation. Stored documentation remains an investigation starting point rather than unquestioned truth; current implementation and diff remain authoritative.

### Issue-driven Development

Implementation does not begin from an unstructured conversation alone. Continuous development is organized around an agreed work contract whose standard representation is an implementation-ready Issue. Unresolved requirements can remain in a human-led discussion until direction, constraints, scope, and completion conditions are clear.

Requirement refinement is not a one-way state machine. If a later adjustment exposes a new unresolved concern, the human can stop implementation and return the topic to discussion.

### Deterministic Fast Path + Agentic Fallback

Repeatable operations remain deterministic when that improves safety, correctness, reproducibility, or token efficiency. Exceptional or insufficiently modeled cases may use agentic fallback, but fallback does not bypass mandatory gates, work contracts, guardrails, or human approval boundaries.

Agent autonomy is therefore not the objective. The objective is to place autonomy where reasoning adds value while fixing workflow elements whose variability creates rework, inconsistency, or risk.

### Observability-driven Improvement

Workflow rules are evaluated from execution evidence rather than a preference for procedural or agentic design. A fixed step that consistently prevents rework remains fixed; a step that repeatedly creates waste or fails to handle contextual variation is a candidate for simplification or delegation back to the agent.

The platform-independent philosophy is defined in `docs/L0_concept/`. Its system responsibilities, operational policies, and implementation are described in `docs/L1_project/` through `docs/L3_implementation/`.

## Features

| Command | Purpose |
|---|---|
| `/work` | Unified implementation entry point for one to three issues. Atomically validates all input before mutation, acquires project context once, routes work to `/task` or task-manager, and owns final cleanup. By default, `/task` workers run in a container that sees only the target repository, the toolkit, and shared Git hooks; for a non-trivial task, two agents other than the parent plan independently, the one with the adopted plan implements it, and the other reviews the PR. Pass `--agent claude`, `--agent codex`, or `--agent agy` to choose the implementing agent, or `--no-container` to run on the host. |
| `/work-multi` | Parent-independent opt-in entry point that creates a detached sibling linked worktree (`<parent>/<repo>-worktree-N`, no temporary branch) via standard `git worktree add --detach`, records it in `${SESSION_TMP_DIR}/work-dir.txt`, links installed toolkit dirs and lazily links needed untracked/ignored paths, and runs `/work` with container workers enabled. Clean merged worktrees are removed automatically in `/work` final cleanup. |
| `/work-multi-auto` | Runs `/triage-issues`, lets you select one to three of the up to five presented issues, hands them to `/work-multi` in the presented order, and stops. Nothing starts before the selection, and each plan still needs its own approval. Use `--no-worktree` to run through `/work` instead. |
| `/work-host` | Recovery entry point for one issue (`/work-host #123`, no options), used only when you ask for it: when Docker or the normal route does not work, or to repair the toolkit itself. Runs everything on the host in the current checkout, from the eligibility check and plan approval through implementation, `/docs-sync`, the PR, an independent sub-agent review (max 3 rounds), CI, merge, and close. It does not depend on `/work`, `/task`, or `/review-merge`, and it runs from assets pinned to the toolkit's `origin/main`, so a change to the toolkit cannot rewrite the checks that judge it. Registered hooks are the exception: they cannot be pinned. |
| `/task-manager` | Internal multi-issue orchestrator delegated by `/work`. Processes the two or three accepted issues strictly one at a time in input order: worker `#(k+1)` starts only after `#k` is squash-merged, and each worker branches from the current `origin/main` (which already contains `#(k-1)`) in the shared working tree — no per-issue worktree. Relays independent per-issue plan approvals as short before/after summaries; as the parent it reviews each Ready PR with a fresh sub-agent (max 3 rounds including evidence-backed re-evaluations; classifies blocking findings as `fix`/`rebut`/`hold` and logs one-line dispositions to the PR), squash-merges it, and refreshes local main in fixed input order. Not a speed optimization — a batch costs no more than the same issues run as sequential `/work`, and a 3-issue batch's wall time is ~3× one issue. |
| `/mtg` | Facilitates a human-led, non-linear discussion for an agenda-labeled issue. The agent reads L0 and the applicable principles, and weighs risks and alternatives before giving an opinion; implementation issues are created only when the user explicitly runs `/new-issue`. |
| `/how` | Standalone read-only investigation that explains how something works, or where code should live, from the current code. Uses one read-only sub-agent when available. |
| `/why` | Standalone read-only investigation that explains why something is the way it is from commits, PRs, and other records. Cites what the authors wrote, labels inferences, and says when the record has no answer. |
| `/triage-issues` | Checks open issues against the current code and docs, then shows up to five that are ready, ordered by priority (security and bug fixes first) and `blocked by`. Issues that are no longer needed are listed separately with the evidence; "OK" closes all of them, or you can approve them by number. `pending`, `agenda`, and parent issues are left out. It does not implement anything. |
| `/new-issue` | Optional pre-`/work` entry point. Turns a rough idea into one or more GitHub issues; for multi-issue batches it can also set native `blocked_by` dependencies for technical ordering. |
| `/review-merge` | Single source of truth for single-shot, read-only PR review, verdict validation, and `/close-issue` invocation; merges only approved PRs. Also defines the CI wait, squash merge, local `main` sync, and merged-branch cleanup procedure shared with `/concept-maker`; the merge script runs from the toolkit's `origin/main`, so a change cannot rewrite the rules that merge it. When `/task-manager` compared two plans, the agent that did not implement reviews the PR; otherwise Antigravity CLI does (`agy` with `gemini-4-neon-medium`, writes and commands denied). By default the reviewer runs in a new container and a new conversation that see the repository and the PR data read-only; if the container cannot be used, it stops with instructions instead of switching to another agent. With `--no-container` it runs `agy` on the host and falls back to a fresh-context sub-agent when `agy` is unavailable or fails. A sub-agent also reviews when the caller is already AGY and named no reviewer. It keeps a record of `reviewer_backend` in `review_result` and final reports. The reviewer selects the applicable principles from the PR diff on its own. A behavioral finding blocks only with a reachable path, a realistic condition, and real harm. Every valid verdict is posted as a PR comment before the merge, and the next review reads it to focus on earlier findings and the fix diff; if the comment cannot be posted, the PR is not merged. Initial reviews omit implementer rationale; optional `rebuttals` allows at most one primary-evidence-backed re-evaluation per blocking finding while keeping security/privacy unconditionally blocking and non-rebuttable. Works standalone (invoking it is the merge approval; reports blocking findings and exits unmerged on `changes_requested` without editing/committing/pushing) and as the review/merge engine called by Phase 3 of `/task` and `/task-manager`. Not routed by `/work`. |
| `/close-issue` | Closes an issue and, when every sub-issue of its parent is closed, the parent chain, decided only by GitHub sub-issue state. Called after the squash merge by `/review-merge` (in both standalone and `/task` / `/task-manager` caller modes; not routed by `/work`). Parent issue numbers are resolved by `review-merge.md` (read-only) and passed in; session-approved does not carry them and the hook is unchanged. |
| `/task` | The only implementation flow behind `/work`, regardless of change size. Work without an issue gets one after plan approval. Phase 1 follows one playbook (feature, bug fix, refactoring, or general) and the principles that apply. The agent commits on the work branch whenever it is useful; the hooks block commits on `main`. After the Ready PR, the parent agent runs a fresh sub-agent review (max 3 rounds including evidence-backed re-evaluations, with a non-rebuttable security/privacy check), classifies blocking findings (`fix`/`rebut`/`hold`), logs one-line dispositions to the PR, applies the relevant principles again when fixing findings or CI failures, pushes fixes to the same PR, then squash-merges and pulls local main; delegated workers stop at the Ready PR handoff. |
| `/docs-sync` | Syncs `docs/*` and README from `git diff`; always called by `/task`, and exits without changes or a commit when no update is needed. On HARD STOP, automatically delegates comprehensive regeneration to `/init-docs` in documentation-only mode, then resumes and writes Docs Sync Result for `/git-pr`. |
| `/git-pr` | Reads PR title/body/docs-sync-result from session temp and creates a ready PR. This is the end of the `/work`/`/task` flow — the parent agent then reviews (fresh sub-agent, max 3 rounds), squash-merges, and refreshes local main. |
| `/init-docs` | Re-observes the repository and reconstructs project design docs. In standalone mode, user approval covers Ready PR creation, squash merge, and fast-forwarding local main; explicit documentation-only mode preserves the current branch and skips commit, push, and PR creation. Creates L0 only when absent. |
| `/rebuild-docs` | Standalone entry point that diagnoses bloated or stale `docs/`, cleans up legacy per-file L3 docs, redundant guides, operational logs under `docs/`, and `AGENTS.md` duplicates with explicit user approval while keeping `docs/L0_concept/` untouched, then delegates re-normalization to `/init-docs` (documentation-only mode). |
| `/concept-maker` | Standalone entry point that processes L0 promotion candidates queued in `docs/.ai/l0_candidates.md` by `/docs-sync`, iterating on wording with the user until explicit approval, then appends to `docs/L0_concept/` and merges through a PR without another confirmation. The only AI-facing write path to L0 besides `/init-docs`'s first-time creation. |
| `skill-improvement <skill-name>` | Reviews native agent logs, records approved improvements, starts `work`, and measures effects after implementation. |
| `principle-improvement [--since YYYY-MM-DD] [--repo OWNER/NAME ...]` | Periodic audit of the playbooks and principles. Measures merged PRs, AI logs, and worker failures, examines follow-up PR chains, spot-checks the test boundaries of two or three PRs, and checks whether addressed mistakes came back. Proposes at most three changes for the user to choose from. Read-only; works only in this repository. |
| `second-opinion` | Internal skill used by `/task-manager` with container workers. Two agents plan the same task independently in read-only containers; the parent compares the plans on four criteria, picks one as the base, grafts only valuable points from the other, names the agent that does not implement as the PR reviewer, and records the outcome in the PR body. Skipped for trivial tasks and host runs. |
| `/coding-general` | Language-independent coding principles. |
| `/coding-py` | Python-specific coding conventions. |
| `/coding-js` | JavaScript-specific coding conventions. |
| `/coding-ts` | TypeScript-specific coding conventions. |
| `/coding-sh` | Shell script-specific coding conventions (ShellCheck). |
| `/coding-react` | Generic React conventions and common anti-patterns. |
| `/coding-nextjs` | Generic Next.js conventions and common anti-patterns. |

## Installation

Choose either or both independent installers:

```bash
./install.sh         # Install project-local Claude Code and Codex CLI assets
./install_global.sh  # Install selected global components (currently status lines)
```

Run `install.sh` from the root of the target Git repository (no agent selection). It installs both Claude Code and Codex CLI assets: it symlinks commands, hooks, project workflow scripts, skills, templates, playbooks, and principles from `components/` into that repository's `.claude/` and `.codex/` directory, registers project-local hooks when `jq` is available, and adds generated paths to `.gitignore`. It does not modify home-directory configuration.

The installer writes `components/AGENTS.md` as a managed block directly into the target `AGENTS.md` (shared by Claude Code v2.1.277+ via the default `claude-md-or-agents-md` fallback, Codex CLI, and Antigravity). Previous toolkit setups (`CLAUDE.md` with an `AGENTS.md -> CLAUDE.md` symlink, a dangling symlink, or a managed `CLAUDE.md` without `AGENTS.md`) are automatically migrated into a single regular `AGENTS.md`. If an independent `CLAUDE.md` remains without symlinking to `AGENTS.md` or importing `@AGENTS.md`, it is left untouched and an `ACTION REQUIRED:` warning is emitted on stderr because Claude Code prioritizes `CLAUDE.md` over `AGENTS.md` by default. Existing content and symlinks are preserved, and reinstalling replaces the block. If the BEGIN/END markers are inconsistent (missing END, multiple blocks, etc.), the file is left untouched with a warning; a legacy copy without markers is not detected and the block is appended again. At the end of the install, one line reports what happened to the file (created / appended / updated / unchanged on stdout; `ACTION REQUIRED:` on stderr when the markers are inconsistent, `components/AGENTS.md` is missing, or an unmigrated `CLAUDE.md` remains). The exit code is unchanged. Workflow references to `commands/*.md` resolve through each agent's project-local `.claude/commands/` or `.codex/commands/` directory.

Installation and shared merges require Python 3 with PyYAML available to `python3 -I`. With no PR workflow, the installer adds `.github/workflows/ci-gate.yml`. Commit it with the installation. If PR jobs already exist, register them all in one workflow under `ci-gate.needs` before reinstalling. The shared merge script requires the gate even in repositories that have not yet rerun the installer.

After updating the toolkit, run `install.sh` again in each target repository to replace symlinks to the previous layout. Restart the agent to discover installed commands and skills. Global links and hook registrations from older installations are not automatically removed; inspect those user settings separately before removing obsolete entries.

Run `install_global.sh` from any directory to select Claude Code or Codex CLI. It currently configures the selected agent's status line in the user environment; it does not install project-local assets. Re-run it to update an old status-line link after moving the toolkit. Codex omits unavailable status items; restart the relevant CLI after changing its configuration.

For Antigravity CLI and App, run the project-local installer first, then follow the [Antigravity setup guide](docs/L2_development/scripts/guides/antigravity.md).

## Usage

```text
/new-issue (optional)
  rough idea -> issue draft(s) -> user runs /work #N

/work #x [#y] [#z] (the normal implementation entry)
  all issues -> atomic read-only preflight -> project context loaded once
  agenda-labeled issue -> /mtg -> human-led discussion and decision making
  one issue or one task without an issue -> task flow: plan approval (creates the issue if missing)
                       -> implement -> related tests -> /docs-sync (no-op if nothing to update) -> ready PR
                       HARD STOP -> /docs-sync runs /init-docs documentation-only -> resumes -> ready PR
                       -> parent agent: fresh sub-agent review (max 3 rounds; fixes pushed to same PR)
                       -> approve: squash merge + local main pull / 3 rounds failed: no merge, reason reported
  two or three issues -> task-manager -> fully serial: one issue at a time in input order,
                       each worker branching from post-squash latest main (no per-issue worktree)
                       -> per-issue plan approval -> per-issue sub-agent review + merge (parent) -> work cleanup

/work [--agent claude|codex|agy] [#x] [#y] [#z] (default: container worker, needs Docker; without an issue number, one is created after plan approval)
  task-manager -> container workers: investigate -> plan (repository read-only; two agents in parallel unless trivial, merged into one plan) -> (approval) -> (no issue: create it) -> implement, related tests, /docs-sync, commit
               -> host: push + ready PR -> review + merge; review fixes resume the same worker conversation

/work --no-container [#x] [#y] [#z] (explicit host execution)
  one issue or one task without an issue -> /task (host)
  two or three issues -> /task-manager (host)

/work-multi (parent-independent opt-in, for concurrent sessions and self-hosting container runs)
  git worktree add --detach (<parent>/<repo>-worktree-N) -> write work-dir.txt -> link .claude/.codex + prepare lazy linker -> runs /work (container worker enabled) -> auto-syncs clean main repo on merge -> deletes the merged work branch -> removes clean merged worktree

/work-host #N (recovery on the host, only on explicit request; no Docker)
  pin toolkit origin/main -> eligibility -> plan approval -> implement + related tests -> /docs-sync -> ready PR
  -> fresh sub-agent review (max 3 rounds) -> ci-gate -> squash merge -> close; run again on the work branch to resume

/triage-issues (open issues in recommended order)
  list-backlog.sh classifies open issues -> read each body and check it against the current code and docs -> order by priority and blocked by
  -> up to five ready issues + separate close candidates -> close only what the user approves

/work-multi-auto (implement issues selected from the triage)
  /triage-issues -> user selects one to three issues -> /work-multi with the selection -> stop
  stopped before any work -> removes the clean worktree and continues with the rest of the selection; error -> deletes nothing, stops, and reports

/task-manager (internal; invoked by /work for two or three accepted issues)
  /work handoff -> one delegated /task worker per issue, launched serially one at a time
  each worker branches from the current origin/main (already contains #(k-1)) in the shared tree
  investigation, planning, and implementation are all serial; per-issue plan approval
  Ready PR handoff -> sub-agent review (max 3) + squash merge in input order -> #(k+1) starts after #k is merged -> cleanup state to /work
  not a speedup: a 3-issue batch's wall time is ~3x one issue
```

Prepare container workers once with `container-worker.sh build` and `container-worker.sh login` (add `--agent codex` or `--agent agy` to prepare Codex CLI or Antigravity CLI; planning and the PR review use the two agents other than the one running `/work`, and `agy` reviews when plans were not compared or `/review-merge` is called directly). A missing image, for example after a toolkit update, is built automatically on the next run; the login stays a manual step. See the [project scripts guide](docs/L2_development/scripts/guides/project_scripts.md).

Site commands are under `site/`:

```bash
cd site && npm run docs:dev
cd site && npm run docs:build
cd site && npm run docs:preview
```

The deployment workflow installs dependencies in `site/` and calls `bash tests/run-ci.sh site-build` on push to `main` and on manual workflow dispatch.
The CI workflow runs ShellCheck against every `*.sh` file, `tests/hooks/test-approval-hooks.sh`, the notification and status hook tests (`test-notify-slack.sh`, `test-tmux-agent-status.sh`, `test-workflow-status.sh`), and the session-state and workflow-contract suites (`test-session-paths.sh`, `test-verify-session-approved.sh`, `test-check-delivery-snapshot.sh`, `test-workflow-contracts.sh`) on push and pull request.

The same workflow runs the local and global installer tests, the Codex status-line setup test, and the work-multi, work-host, task-manager, playbook and principle, container worker, PR merge, backlog listing, PR-only ruleset, and pending log tests. A separate job tests the container worker's isolation with real Docker and fake agent CLIs. Pull requests also build the VitePress site without deploying it, and the `ci-gate` job passes only when no other job failed or was cancelled.

`components/scripts/require-pr-for-main.sh` creates a GitHub ruleset that accepts changes to the default branch only through PRs and requires `ci-gate` where PRs report it. See the [project-local scripts guide](docs/L2_development/scripts/guides/project_scripts.md).

Run the same CI verification groups from an already prepared local environment with `bash tests/run-ci.sh`. The Docker test is separate because it needs a running Docker: `bash tests/run-ci.sh docker-integration`. GitHub Actions prepares its runner and calls the same script by group.

Individual local verification commands:

```bash
bash tests/hooks/test-approval-hooks.sh
bash tests/hooks/test-session-paths.sh
bash tests/commands/test-mtg.sh
bash tests/commands/test-coding-guidelines.sh
bash tests/commands/test-workflow-contracts.sh
bash tests/commands/test-work-multi.sh
bash tests/commands/test-work-host.sh
bash tests/commands/test-task-manager.sh
bash tests/commands/test-playbooks-principles.sh
bash tests/install/test-install.sh
bash tests/install/test-setup-statusline-for-codex.sh
bash tests/scripts/test-link-worktree-untracked.sh
bash tests/scripts/test-rename-thread.sh
bash tests/scripts/test-worktree-status.sh
bash tests/scripts/test-verify-session-approved.sh
bash tests/scripts/test-check-delivery-snapshot.sh
bash tests/scripts/test-container-worker.sh
bash tests/scripts/test-container-worker-docker.sh
bash tests/scripts/test-merge-pr.sh
bash tests/scripts/test-list-backlog.sh
bash tests/scripts/test-require-pr-for-main.sh
bash tests/scripts/test-pending-log.sh
uv run --locked pytest tests/scripts/
shellcheck -x $(find . -not -path "./node_modules/*" -not -path "./site/node_modules/*" -not -path "./.git/*" -iname "*.sh")
```

For Python tests, install `uv` and run `uv sync --locked` once to create the ignored `.venv/`. Run the tests with `uv run --locked pytest tests/scripts/`, or activate `.venv` to use `pytest` directly.


## Design Principles

- The repository defines workflow structure; the agent designs contextual solutions; humans retain direction and approval.
- Normalize repository knowledge and reuse evidence-backed investigation paths instead of rediscovering everything for every task.
- Treat agreed work contracts, normally represented by implementation-ready Issues, as the basic units of continuous development.
- Keep requirement refinement flexible, but do not let the agent silently decide unresolved direction or scope.
- Do not allow the agent to skip mandatory gates, procedure order, required artifacts, or approval points.
- Plan approval shows a short before/after summary, the playbook, the decision each applied principle changed, the task list, and one question; the full internal plan still governs implementation and review, and is shown on request. When an upstream constraint would make the in-scope work only a workaround, the agent recommends pausing to fix the upstream first, and the human decides.
- Run only related tests locally and leave the full suite to CI, which must pass before a merge.
- Use deterministic procedures where they improve safety, correctness, reproducibility, or token efficiency.
- Use agentic fallback for exceptional cases without bypassing guardrails or approval boundaries.
- Improve workflow rules from observed execution evidence rather than preference for autonomy or procedure.
- `git diff` is truth for docs sync; PR text is supplemental.
- `/task` Phase 1 is implementation-only (code, tests, and concise in-code Why comments) and never edits `docs/*` or `README.md`; `/docs-sync` (Phase 2 Step 2) owns all single-direction `implementation code -> docs/` projection updates, `docs/.ai/repo.profile.json` sync, and SSOT / `docs/` purity enforcement (no L3 per-file docs or automated `git log` pasting; AI operational logs live under repository-root `logs/`).
- `/docs-sync` makes minimal updates and, when the structure can no longer be explained locally, runs `/init-docs` in documentation-only mode before resuming its normal commit/result flow.
- `/work` owns atomic issue preflight, one-time project context, routing, and final workspace/stash cleanup for both single and multiple issue work.
- `/task-manager` runs delegated `/task` workers strictly one at a time in user-provided order — each `#k` branches from the post-squash `origin/main` that already contains `#(k-1)`, in the shared working tree with no per-issue worktree — so divergence conflicts cannot arise and delivery stays sequential. It is not a speed optimization (a batch costs no more than the same issues run as sequential `/work`) and does not duplicate `/work` investigation or `/task` implementation contracts. Only read-only planning runs in parallel; one worker implements.
- `/task` parent agents (the top-level agent for a single issue, `/task-manager` for batches) review each Ready PR with a fresh sub-agent (max 3 rounds, security/privacy included), then squash-merge with the head SHA pinned and fast-forward local main; fixes are pushed to the same PR. Delegated workers only return the Ready PR handoff.
- `/init-docs` defaults to standalone mode; documentation-only mode is used only when explicitly instructed and never creates a branch, commit, push, or PR.
- Project-local toolkit assets are symlinks to this repository; global components are installed separately.
- Workspace cleanup uses stash; destructive git operations require explicit human control.
- `docs/L0_concept/` is 100% user-controlled; the only AI write path is `/concept-maker`'s per-candidate wording review and explicit approval, besides `/init-docs`'s first-time creation.

## Documentation

The project documentation is maintained under `docs/`, with `docs/.ai/repo.profile.json` as the machine-readable inventory and `docs/L3_implementation/specification_summary.md` as the primary cross-file implementation reference. Script usage guides cover [repository Python scripts](docs/L2_development/scripts/guides/python_scripts.md), [project-local scripts](docs/L2_development/scripts/guides/project_scripts.md), [global scripts](docs/L2_development/scripts/guides/global_scripts.md), and [Antigravity setup](docs/L2_development/scripts/guides/antigravity.md). AI operational logs live under repository-root `logs/` (`logs/log_ai_mistakes.md` and `logs/log_workflow_stops.md`). The agent saves each entry at once in the shared Git directory, and the next PR brings it into the logs, so a PR can contain entries from other work; `issue_pr:` in each entry names its origin.

For cross-repository PR metrics, run `python3 scripts/analyze_playbook_principles.py` with one `--repo owner/name` per repository. It links the mistake and stop logs on each repository's default branch to that repository's PRs; without `--repo`, it reads the local logs. The report also flags repeated open mistakes, and fix, test, or rule PRs that quickly followed another PR on the same files. To summarize container worker outcomes and durations by agent and repository, and to count `--no-container` runs, run `python3 scripts/analyze_worker_friction.py` (add `--since YYYY-MM-DD` to limit the period). It reads the run log that `container-worker.sh` keeps on the host.

## Repository Structure

```text
.github/workflows/deploy.yml      GitHub Actions for VitePress -> GitHub Pages
.github/workflows/test.yml        GitHub Actions running the test suites, ShellCheck, and the ci-gate check
components/                   installable toolkit assets
  AGENTS.md                   common instructions written into a target repo
  commands/                   workflow specifications (source of truth)
  skills/                     Codex wrappers for the command specifications
  hooks/                      agent hooks and shared helpers
  playbooks/                  how /task approaches each kind of work
  principles/                 design principles and their index
  scripts/                    project workflow shell scripts
  templates/                  issue, PR, README, and AI log templates
components_global/            global assets (currently status lines)
agy/                          Antigravity integration installer, hooks, and CLI status line
scripts/                      Python scripts used by this repository
docs/                         /init-docs generated L0-L3 design docs
logs/                         AI operational logs (log_ai_mistakes.md, log_workflow_stops.md) and ignored local logs
site/                         VitePress documentation site
tests/                        verification scripts
install.sh                    project-local asset installer
install_global.sh             global component installer
AGENTS.md                     this repository's own project-local AI operating guidance
```
