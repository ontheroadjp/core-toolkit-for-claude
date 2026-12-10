# core-toolkit-for-claude

A structured AI-driven development workflow toolkit for Claude Code and Codex CLI. It packages slash-command specifications, Codex skills, Claude/Codex hook scripts, shared templates, and a VitePress documentation site.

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
| `/work` | Unified implementation entry point for one to three issues. Atomically validates all input before mutation, acquires project context once, includes GitHub destinations and push scope in plan approval, routes single work to task/patch and accepted batches to task-manager, and owns final cleanup. |
| Work-run observability | Records privacy-preserving lifecycle events for one logical `/work` run and delegated workers under `logs/work-runs/`; `scripts/analyze_work_runs.py` summarizes status, timing, concurrency, and session correlation without reading full agent transcripts. |
| `/work-multi` | Explicit opt-in entry point that runs the exact same `/work` workflow inside a dedicated `EnterWorktree`-isolated worktree, for deliberate concurrent-session use. Records the original working tree and links only explicitly needed untracked/ignored paths; its self-created links are automatically excluded from status checks. |
| `/task-manager` | Internal multi-issue orchestrator delegated by `/work`. Processes the two or three accepted issues strictly one at a time in input order: worker `#(k+1)` starts only after `#k` is squash-merged, and each worker branches from the current `origin/main` (which already contains `#(k-1)`) in the shared working tree — no per-issue worktree. Relays independent per-issue plan approvals; as the parent it reviews each Ready PR with a fresh sub-agent (max 3 rounds), squash-merges it, and refreshes local main in fixed input order. Not a speed optimization — a batch costs no more than the same issues run as sequential `/work`, and a 3-issue batch's wall time is ~3× one issue. |
| `/mtg` | Facilitates a human-led, non-linear discussion for an agenda-labeled issue; implementation issues are created only when the user explicitly runs `/new-issue`. |
| `/analyze-access` | Aggregates `logs/access/*.log` via a Python script, then prints a KPI dashboard (duplicate-read waste) followed by Key Findings & Proposals, and writes an HTML report to `logs/reports/access/`. |
| `/analyze-auto-approve` | Aggregates `logs/auto-approve/*.log` via a Python script, then prints a KPI dashboard (auto-approval rate, routine-op user-prompt rate) followed by Key Findings & Proposals, and writes an HTML report to `logs/reports/auto-approve/`. |
| `/analyze-token-usage` | Aggregates `logs/token-usage/*.log` via a Python script (deduping per-session cumulative rows), then prints a KPI dashboard (cache efficiency) followed by Key Findings & Proposals, and writes an HTML report to `logs/reports/token-usage/`. |
| `/analyze-hazard-scan` | Standalone entry point that analyzes auto-approve allowlist candidates and access-log duplicate-read hazards, then files human-reviewed `hazard-candidate` issues after one batch user approval. Never modifies the hook itself. |
| `/triage-issues` | Standalone entry point for reviewing and cleaning up open issues so they are ready for `/work #N`. |
| `/triage-issues-for-hazard` | Standalone entry point that lists `hazard-candidate` labeled issues, discloses each source-specific hazard analysis verbatim, and on a per-issue yes/no gate directs the user to run `/work #N` themselves. On yes, swaps the issue's label from `hazard-candidate` to `triage-approved` (clearing `/work`'s gate); no other GitHub writes, and never invokes `/work` itself. |
| `/new-issue` | Optional pre-`/work` entry point. Turns a rough idea into one or more GitHub issues; for multi-issue batches it can also set native `blocked_by` dependencies for technical ordering. |
| `/review-merge` | Standalone entry point. Reviews an existing PR (including PRs not created by `/task`) with a fresh-context sub-agent using the `task.md` Phase 3 rules (max 3 rounds), then squash merges on approve. Invoking it is the merge approval. Not routed by `/work`. |
| `/close-issue` | Closes an issue and, when every sub-issue of its parent is closed, the parent chain, decided only by GitHub sub-issue state. Called after the squash merge by `/review-merge` and `/task` Phase 3 (not routed by `/work`). Parent issue numbers are pre-approved in the plan as `tool:gh_issue_write:<parent>`; no hook change. |
| `/patch` | Delegated by `/work` for lightweight fixes without docs changes. |
| `/task` | Delegated by `/work` for implementation that requires docs changes. After the Ready PR, the parent agent runs a fresh sub-agent review (max 3 rounds, including a security/privacy check), pushes fixes to the same PR, then squash-merges and pulls local main; delegated workers stop at the Ready PR handoff. |
| `/docs-sync` | Syncs `docs/*` and README from `git diff`; on HARD STOP, automatically delegates comprehensive regeneration to `/init-docs` in documentation-only mode, then resumes and writes Docs Sync Result for `/git-pr`. |
| `/git-commit` | Normalizes WIP commits when needed, checks staged changes, and creates a Conventional Commit. |
| `/git-pr` | Reads PR title/body/docs-sync-result from session temp and creates a ready PR. This is the end of the `/work`/`/task` flow — the parent agent then reviews (fresh sub-agent, max 3 rounds), squash-merges, and refreshes local main. |
| `/init-docs` | Re-observes the repository and reconstructs project design docs. In standalone mode, user approval covers Ready PR creation, squash merge, and fast-forwarding local main; explicit documentation-only mode preserves the current branch and skips commit, push, and PR creation. Creates L0 only when absent. |
| `/concept-maker` | Standalone entry point that processes L0 promotion candidates queued in `docs/.ai/l0_candidates.md` by `/docs-sync`, iterating on wording with the user until explicit approval, then appends to `docs/L0_concept/`. The only AI-facing write path to L0 besides `/init-docs`'s first-time creation. |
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
./install.sh         # Install project-local Claude Code or Codex CLI assets
./install_global.sh  # Install selected global components (currently status lines)
```

Run `install.sh` from the root of the target Git repository and select Claude Code or Codex CLI. It symlinks commands, hooks, project workflow scripts, skills, and templates from `components/` into that repository's `.claude/` or `.codex/` directory, registers project-local hooks when `jq` is available, and adds generated paths to `.gitignore`. It does not modify home-directory configuration.

The installer writes `components/CLAUDE.md` as a managed block into the target `CLAUDE.md` (Claude) or `AGENTS.md` (Codex). Existing content and symlinks are preserved, and reinstalling replaces the block. If the BEGIN/END markers are inconsistent (missing END, multiple blocks, etc.), the file is left untouched with a warning; a legacy copy without markers is not detected and the block is appended again. At the end of the install, one line reports what happened to the file (created / appended / updated / unchanged on stdout; `ACTION REQUIRED:` on stderr when the markers are inconsistent or `components/CLAUDE.md` is missing). The exit code is unchanged. Workflow references to `commands/*.md` resolve through the selected agent's project-local `.claude/commands/` or `.codex/commands/` directory.

After updating the toolkit, run `install.sh` again in each target repository to replace symlinks to the previous layout. Restart the agent to discover installed commands and skills. Global links and hook registrations from older installations are not automatically removed; inspect those user settings separately before removing obsolete entries.

Run `install_global.sh` from any directory to select Claude Code, Codex CLI, or Agy. It currently configures the selected agent's status line in the user environment; it does not install project-local assets. Re-run it to update an old status-line link after moving the toolkit. Codex omits unavailable status items; restart the relevant CLI after changing its configuration.

## Usage

```text
/new-issue (optional)
  rough idea -> issue draft(s) -> user runs /work #N

/work #x [#y] [#z] (only implementation entry)
  all issues -> atomic read-only preflight -> project context loaded once
  agenda-labeled issue -> /mtg -> human-led discussion and decision making
  hazard-candidate issue -> stops, tells user to run /triage-issues-for-hazard first
  one issue, docs not required -> patch flow: branch -> commit -> user ff-merges
  one issue, docs required     -> task flow: issue -> implement -> /docs-sync -> ready PR
                       HARD STOP -> /docs-sync runs /init-docs documentation-only -> resumes -> ready PR
                       -> parent agent: fresh sub-agent review (max 3 rounds; fixes pushed to same PR)
                       -> approve: squash merge + local main pull / 3 rounds failed: no merge, reason reported
  two or three issues -> task-manager -> fully serial: one issue at a time in input order,
                       each worker branching from post-squash latest main (no per-issue worktree)
                       -> per-issue plan approval -> per-issue sub-agent review + merge (parent) -> work cleanup

/work-multi (opt-in, for deliberate concurrent sessions)
  EnterWorktree -> new isolated worktree -> lazily link needed untracked files -> runs /work unchanged

/task-manager (internal; invoked by /work for two or three accepted issues)
  /work handoff -> one delegated /task worker per issue, launched serially one at a time
  each worker branches from the current origin/main (already contains #(k-1)) in the shared tree
  investigation, planning, and implementation are all serial; per-issue plan approval
  Ready PR handoff -> sub-agent review (max 3) + squash merge in input order -> #(k+1) starts after #k is merged -> cleanup state to /work
  not a speedup: a 3-issue batch's wall time is ~3x one issue
```

Site commands are under `site/`:

```bash
cd site && npm run docs:dev
cd site && npm run docs:build
cd site && npm run docs:preview
```

CI runs `npm ci` and `npm run docs:build` in `site/` on push to `main` and on manual workflow dispatch.
A separate CI workflow runs ShellCheck against every `*.sh` file on push and pull request.
Another CI workflow runs `tests/hooks/test-approval-hooks.sh` on push and pull request.

Local verification commands:

```bash
bash tests/hooks/test-approval-hooks.sh
bash tests/hooks/test-session-paths.sh
bash tests/commands/test-mtg.sh
bash tests/commands/test-coding-guidelines.sh
bash tests/commands/test-workflow-contracts.sh
bash tests/commands/test-work-multi.sh
bash tests/commands/test-task-manager.sh
bash tests/commands/test-hazard-workflows.sh
bash tests/install/test-install.sh
bash tests/install/test-setup-statusline-for-codex.sh
bash tests/scripts/test-link-worktree-untracked.sh
bash tests/scripts/test-rename-thread.sh
bash tests/scripts/test-worktree-status.sh
bash tests/scripts/test-work-run-events.sh
uv run --locked pytest tests/scripts/
python3 scripts/analyze_work_runs.py logs/work-runs
shellcheck -x $(find . -not -path "./node_modules/*" -not -path "./site/node_modules/*" -not -path "./.git/*" -iname "*.sh")
```

For Python tests, install `uv` and run `uv sync --locked` once to create the ignored `.venv/`. Run the tests with `uv run --locked pytest tests/scripts/`, or activate `.venv` to use `pytest` directly.


## Design Principles

- The repository defines workflow structure; the agent designs contextual solutions; humans retain direction and approval.
- Normalize repository knowledge and reuse evidence-backed investigation paths instead of rediscovering everything for every task.
- Treat agreed work contracts, normally represented by implementation-ready Issues, as the basic units of continuous development.
- Keep requirement refinement flexible, but do not let the agent silently decide unresolved direction or scope.
- Do not allow the agent to skip mandatory gates, procedure order, required artifacts, or approval points.
- Use deterministic procedures where they improve safety, correctness, reproducibility, or token efficiency.
- Use agentic fallback for exceptional cases without bypassing guardrails or approval boundaries.
- Improve workflow rules from observed execution evidence rather than preference for autonomy or procedure.
- `git diff` is truth for docs sync; PR text is supplemental.
- `/task` creates and updates L3 per-file docs (`docs/L3_implementation/<source-path>.md`) as part of implementation; `/docs-sync` handles all other docs updates and auto-inserts `git log --oneline -10` output into the `## 変更履歴（git log より自動生成）` section of existing L3 per-file docs.
- `/docs-sync` makes minimal updates and, when the structure can no longer be explained locally, runs `/init-docs` in documentation-only mode before resuming its normal commit/result flow.
- `/work` owns atomic issue preflight, one-time project context, routing, and final workspace/stash cleanup for both single and multiple issue work.
- `/task-manager` runs delegated `/task` workers strictly one at a time in user-provided order — each `#k` branches from the post-squash `origin/main` that already contains `#(k-1)`, in the shared working tree with no per-issue worktree — so divergence conflicts cannot arise and delivery stays sequential. It is not a speed optimization (a batch costs no more than the same issues run as sequential `/work`) and does not duplicate `/work` investigation or `/task` implementation contracts.
- `/task` parent agents (the top-level agent for a single issue, `/task-manager` for batches) review each Ready PR with a fresh sub-agent (max 3 rounds, security/privacy included), then squash-merge with `--match-head-commit` and fast-forward local main; fixes are pushed to the same PR. Delegated workers only return the Ready PR handoff.
- `/init-docs` defaults to standalone mode; documentation-only mode is used only when explicitly instructed and never creates a branch, commit, push, or PR.
- Project-local toolkit assets are symlinks to this repository; global components are installed separately.
- Workspace cleanup uses stash; destructive git operations require explicit human control.
- `docs/L0_concept/` is 100% user-controlled; the only AI write path is `/concept-maker`'s per-candidate wording review and explicit approval, besides `/init-docs`'s first-time creation.

## Documentation

The project documentation is maintained under `docs/`. Script usage guides cover [repository Python scripts](docs/L2_development/scripts/guides/python_scripts.md), [project-local scripts](docs/L2_development/scripts/guides/project_scripts.md), and [global scripts](docs/L2_development/scripts/guides/global_scripts.md). [Module guides](docs/L2_development/module_guides/) describe commands, hooks, skills, templates, and tests. Individual implementation specifications remain under `docs/L3_implementation/`.

## Repository Structure

```text
.github/workflows/deploy.yml      GitHub Actions for VitePress -> GitHub Pages
.github/workflows/shellcheck.yml  GitHub Actions running ShellCheck against all *.sh
.github/workflows/test.yml        GitHub Actions running the approval hooks test suite
components/                   installable toolkit assets
  CLAUDE.md                   common instructions written into a target repo
  commands/                   workflow specifications (source of truth)
  skills/                     Codex wrappers for the command specifications
  hooks/                      agent hooks and shared helpers
  scripts/                    project workflow shell scripts
components_global/            global assets (currently status lines)
  templates/                  issue, PR, README, and AI log templates
scripts/                      Python scripts used by this repository
docs/                         /init-docs generated L0-L3 design docs
site/                         VitePress documentation site
tests/                        verification scripts
install.sh                    project-local asset installer
install_global.sh             global component installer
CLAUDE.md                     this repository's own project-local AI operating guidance
AGENTS.md                     symlink to CLAUDE.md (project-local) for Codex CLI
```
