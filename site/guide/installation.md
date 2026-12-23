# Installation

## Project-local toolkit

Run the installer from the target Git repository. It sets up both Claude Code and Codex CLI.

```bash
/path/to/core-toolkit-for-claude/install.sh
```

The installer symlinks project assets from `components/` into `.claude/` and `.codex/`. It updates the managed block directly in `AGENTS.md` (used by Claude Code v2.1.277+ via the default `claude-md-or-agents-md` setting, Codex CLI, and Antigravity). Previous toolkit setups (`CLAUDE.md` with an `AGENTS.md -> CLAUDE.md` symlink, or a managed `CLAUDE.md`) are automatically migrated into `AGENTS.md`. If an independent `CLAUDE.md` remains without importing `@AGENTS.md`, the installer leaves it untouched and emits an `ACTION REQUIRED` warning because Claude Code prioritizes `CLAUDE.md` over `AGENTS.md` by default. After updating the toolkit, rerun the installer in each project and restart your agent.

## Optional global components

Run the independent global installer from any directory:

```bash
/path/to/core-toolkit-for-claude/install_global.sh
```

Select Claude Code or Codex CLI. Assets in `components_global/` currently configure status lines. Re-run this installer to update old status-line links. The project installer does not change global configuration, and the global installer does not modify a project.

Older global toolkit hooks and links are not removed automatically. Inspect user settings before removing obsolete entries. Codex users should review and trust registered project hooks with `/hooks`.

## Requirements

Git, the selected agent, and `jq` for automatic hook configuration. `gh` authentication is required for GitHub workflows.
