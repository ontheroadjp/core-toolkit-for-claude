# Developer Documentation

Implementation details are available in the [specification](./specification). For routing and delivery, see [the /work flow](../guide/#work).

## Design principles

The installer links toolkit assets into each target repository. `/task` documents changed source files, and `/docs-sync` uses the Git diff to keep the rest of the docs in sync. If the diff requires broader reconstruction, it runs `/init-docs` in documentation-only mode and then resumes.

## Scripts

Project helpers in `components/scripts/` check workspace state, verify the approved work scope, and check the GitHub delivery destination. The separate `scripts/aggregate_native_logs.py` aggregates native agent logs into a weekly summary.

## Template

The `components/templates/` directory contains `issue.md`, `pr.md`, `readme.md`, and the two workflow log templates. The installer links these into each client’s project-local `templates/` directory.
