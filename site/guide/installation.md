# Installation

## Project-local toolkit

From the target Git repository root, run the toolkit installer and select Claude Code or Codex CLI:

```bash
/path/to/core-toolkit-for-claude/install.sh
```

The installer links assets from `components/` into the selected project-local `.claude/` or `.codex/` directory and adds shared instructions as a managed block to `CLAUDE.md` or `AGENTS.md`. Existing instruction content is preserved. Re-run the installer in each repository after updating the toolkit to refresh links from the former layout. Restart the agent after installation.

## Optional global components

Run the independent global installer from any directory:

```bash
/path/to/core-toolkit-for-claude/install_global.sh
```

Select Claude Code, Codex CLI, or Agy. Assets in `components_global/` currently configure status lines. Re-run this installer to update old status-line links. The project installer does not change global configuration, and the global installer does not modify a project.

Older global toolkit hooks and links are not removed automatically. Inspect user settings before removing obsolete entries. Codex users should review and trust registered project hooks with `/hooks`.

## Requirements

Git, the selected agent, and `jq` for automatic hook configuration. `gh` authentication is required for GitHub workflows.
