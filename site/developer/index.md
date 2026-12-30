# Developer Documentation

Implementation details are available in the [specification](./specification). For routing and delivery, see [the /work flow](../guide/#work).

## Design principles

`install.sh` links toolkit assets (commands, hooks, scripts, skills, templates, playbooks, and principles) into each target repository and maintains the shared `AGENTS.md` managed block used by Claude Code and Codex CLI. When a target repository has no pull-request workflow, the installer also creates `.github/workflows/ci-gate.yml`.

Documentation follows a unidirectional projection model (`implementation code -> docs/`). Phase 1 of `/task` edits only code, tests, and inline Why comments—never `docs/*` or `README.md`. Phase 2 runs `/docs-sync`, which updates all docs and `docs/.ai/repo.profile.json` from `git diff main...HEAD`. If the diff triggers a broad reconstruction (HARD STOP), `/docs-sync` automatically runs `/init-docs` in documentation-only mode and resumes. L0 (`docs/L0_concept/`) is user-owned; additions to existing L0 docs happen only through `/concept-maker` after explicit user approval.

## Scripts

`components/scripts/` provides workflow helpers. Except for `require-pr-for-main.sh`, `install.sh` links them into each agent’s `scripts/` directory.

- `worktree-status.sh` / `link-worktree-untracked.sh`: inspect workspace state and manage lazy symlinks or isolated virtual environments for `/work-multi`.
- `verify-session-approved.sh` / `check-delivery-snapshot.sh`: verify the Phase 1 approved scope, generate `session-approved`, and check the delivery snapshot before push or PR operations.
- `merge-pr.sh`: execute the shared merge flow from `origin/main` (`ci-gate` verification, `--match-head-commit` squash merge, local `main` sync, and merged branch cleanup).
- `container-worker.sh`: start, resume, and stop disposable Docker containers running the workers and reviewers of `/work`.
- `rename-thread.sh`: update the Claude Code thread title to the active work branch name.
- `require-pr-for-main.sh`: configure a default-branch ruleset requiring pull requests and `ci-gate` (run directly from the toolkit; not symlinked by `install.sh`).

`scripts/aggregate_native_logs.py` aggregates native Claude Code and Codex CLI logs by ISO week and appends summaries to `logs/native-weekly/summary.jsonl`.

## Template

The `components/templates/` directory contains `issue.md`, `pr.md`, `readme.md`, and the two workflow log templates (`log_ai_mistakes.md`, `log_workflow_stops.md`). The installer links these Markdown templates into each client’s project-local `templates/` directory. It also ships `ci-gate.yml`, which `install.sh` copies to `.github/workflows/ci-gate.yml` when a target repository has no pull-request workflow.

## Playbooks and principles {#playbooks-and-principles}

`components/playbooks/` describes how to work on a feature (`feature`), a bug fix (`bugfix`), a refactoring (`refactoring`), or any change that is none of these (`general`). Each playbook is a module that inserts steps into the four-item ToDo of Phase 1 (check the current state, draft the plan, implement, verify and commit), so several can be combined. Two exploration modules are used on top of these: `investigation` researches how something works and why it is that way before the plan is written, and `prototype` settles one design question with a throwaway experiment kept outside the repository. Approval gates stay the same whichever playbooks are used. `components/principles/` holds criteria for design decisions, one per file. In Phase 1, `/task` reads `principles/INDEX.md`, picks every playbook and principle that applies, and records why each playbook applied and which decisions the principles changed. The `/review-merge` reviewer picks principles from the PR diff on its own, and `/task` applies them again when it fixes review findings or CI failures. `/mtg` reads L0 and the principles that apply to the topic before it makes proposals.

Instructions you have confirmed come first, then hard constraints (L0, security, and the `coding-*` rules), then the principles. Vague implementation notes and unwritten habits come last. If an instruction conflicts with a principle, the agent raises the concern and suggests an alternative, and follows the instruction only after you confirm it. This order never waives approval gates, the ban on direct L0 edits, or security and privacy findings.

The installer links both directories for Claude Code and Codex CLI. The content is adapted from [pstack](https://github.com/backnotprop/pstack) (MIT License), except the `curate-principles` and `least-privilege-and-separation` principles, which are original to this toolkit.

The principles are listed below by the kind of decision they guide.

### Design

| Principle | What it asks for |
|---|---|
| `foundational-thinking` | Decide the shape of the data and the groundwork before writing logic, and fix a poor shape at its source. |
| `model-the-domain` | Gather knowledge scattered across conditionals into one data structure that fits the domain. |
| `boundary-discipline` | Validate external input once at the system boundary, convert it to internal types, and trust those types inside. |
| `type-system-discipline` | Use types to make invalid states impossible to write. |
| `redesign-from-first-principles` | Design a new requirement as if it had been there from the start, instead of bolting it on. |
| `exhaust-the-design-space` | When a design has no precedent in the codebase, compare it with a genuinely different option before deciding. |
| `make-operations-idempotent` | Make state-changing operations reach the same correct state however often they run or wherever they stopped. |
| `least-privilege-and-separation` | Give each worker only the permissions it needs, start read-only, and keep delivery credentials away from whatever does the work. |

### Making changes

| Principle | What it asks for |
|---|---|
| `subtract-before-you-add` | Remove what is not needed first, then build on the simpler base. |
| `laziness-protocol` | Choose the smallest change that solves the problem, and add no speculative abstractions. |
| `migrate-callers-then-delete-legacy-apis` | When replacing an internal API, move every caller and delete the old one in the same change. |
| `minimize-reader-load` | Reduce the layers a reader must follow and the state they must remember. |
| `build-the-lever` | Do non-trivial work with a rerunnable script, not by hand, even if it happens only once. |
| `sequence-verifiable-units` | Split multi-step work into small units that can each be checked, and move on only when the current one passes. |
| `guard-the-context-window` | Narrow down what to read, and keep conclusions and their sources instead of raw output. |
| `curate-principles` | Add a rule only when real experience supports it, put it where it belongs, and refine an existing one if they overlap. |

### Defects and verification

| Principle | What it asks for |
|---|---|
| `fix-root-causes` | Fix the place where the system first went wrong, not where the symptom appeared. |
| `attack-the-premise` | After two failed fixes based on the same premise, question the premise before trying a third. |
| `test-behavior-not-implementation` | Test what users can observe, not internal details. |
| `prove-it-works` | Before calling work done, check the real result directly. |
| `encode-lessons-in-structure` | Prevent repeated mistakes with types, lint, or tests instead of more written reminders. |

## Tests and CI

Run the tests and lint relevant to your change locally, and leave the full suite to CI. Running `bash tests/run-ci.sh` with no arguments executes all verification groups except the Docker integration test; pass a group name (`approval-hooks`, `installer-tests`, `workflow-tests`, `site-build`, `shellcheck`, or `docker-integration`) to run one group.

In GitHub Actions (`.github/workflows/test.yml`), the `ci-gate` job aggregates all pull-request checks into a single required status. Merging requires a passing `ci-gate` on the target head commit.
