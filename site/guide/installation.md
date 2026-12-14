# Installation

## Project-local toolkit

Run the installer from the target Git repository. It sets up both Claude Code and Codex CLI.

```bash
/path/to/core-toolkit-for-claude/install.sh
```

The installer symlinks project assets from `components/` into `.claude/` and `.codex/`. It updates the managed block in `CLAUDE.md` and creates an `AGENTS.md` symlink to it when absent. Existing independent `AGENTS.md` files or links are preserved. After updating the toolkit, rerun the installer in each project and restart your agent.

## Optional global components

Run the independent global installer from any directory:

```bash
/path/to/core-toolkit-for-claude/install_global.sh
```

Select Claude Code or Codex CLI. Assets in `components_global/` currently configure status lines. Re-run this installer to update old status-line links. The project installer does not change global configuration, and the global installer does not modify a project.

Older global toolkit hooks and links are not removed automatically. Inspect user settings before removing obsolete entries. Codex users should review and trust registered project hooks with `/hooks`.

## Requirements

Git, the selected agent, and `jq` for automatic hook configuration. `gh` authentication is required for GitHub workflows.
