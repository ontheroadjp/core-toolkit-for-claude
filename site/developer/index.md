# Developer Documentation

Implementation details are available in the [specification](./specification). For routing and delivery, see [the /work flow](../guide/#work).

## Design principles

The installer links toolkit assets into each target repository. `/task` documents changed source files, and `/docs-sync` uses the Git diff to keep the rest of the docs in sync. If the diff requires broader reconstruction, it runs `/init-docs` in documentation-only mode and then resumes.

## Scripts

Project helpers in `components/scripts/` check workspace state, verify the approved work scope, and check the GitHub delivery destination. The separate `scripts/aggregate_native_logs.py` aggregates native agent logs into a weekly summary.

## Template

The `components/templates/` directory contains `issue.md`, `pr.md`, `readme.md`, and the two workflow log templates. The installer links these into each client’s project-local `templates/` directory.

## Playbooks and principles {#playbooks-and-principles}

`components/playbooks/` describes how to work on a feature, a bug fix, a refactoring, or any other change. `components/principles/` holds criteria for design decisions, one per file. In Phase 1, `/task` reads `principles/INDEX.md`, picks one playbook and the principles that apply, and records the decisions they changed in its plan. The `/review-merge` reviewer picks principles from the PR diff on its own, and `/task` applies them again when it fixes review findings or CI failures.

Instructions you have confirmed come first, then hard constraints (L0, security, and the `coding-*` rules), then the principles. Vague implementation notes and unwritten habits come last. If an instruction conflicts with a principle, the agent raises the concern and suggests an alternative, and follows the instruction only after you confirm it. This order never waives approval gates, the ban on direct L0 edits, or security and privacy findings.

The installer links both directories for Claude Code and Codex CLI. The content is adapted from [pstack](https://github.com/backnotprop/pstack) (MIT License), except `curate-principles` and `least-privilege-and-separation`, which are original to this toolkit.

The principles are listed below by the kind of decision they guide.

### Design

| Principle | What it asks for |
|---|---|
| `model-the-domain` | Gather knowledge scattered across conditionals into one data structure that fits the domain. |
| `boundary-discipline` | Validate external input once at the system boundary, convert it to internal types, and trust those types inside. |
| `type-system-discipline` | Use types to make invalid states impossible to write. |
| `redesign-from-first-principles` | Design a new requirement as if it had been there from the start, instead of bolting it on. |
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
| `curate-principles` | Add a rule only when real experience supports it, put it where it belongs, and refine an existing one if they overlap. |

### Defects and verification

| Principle | What it asks for |
|---|---|
| `fix-root-causes` | Fix the place where the system first went wrong, not where the symptom appeared. |
| `attack-the-premise` | After two failed fixes based on the same premise, question the premise before trying a third. |
| `test-behavior-not-implementation` | Test what users can observe, not internal details. |
| `prove-it-works` | Before calling work done, check the real result directly. |
| `encode-lessons-in-structure` | Prevent repeated mistakes with types, lint, or tests instead of more written reminders. |
