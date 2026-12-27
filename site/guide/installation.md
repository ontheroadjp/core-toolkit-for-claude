# Installation

## Project-local toolkit

Run the installer from the root of the target Git repository. It sets up both Claude Code and Codex CLI.

```bash
/path/to/core-toolkit-for-claude/install.sh
```

The installer symlinks project assets from `components/` into `.claude/` and `.codex/`. It also adds or updates a managed block in `AGENTS.md`, which Claude Code (v2.1.277+ with the default `claude-md-or-agents-md` setting), Codex CLI, and Antigravity all read. Content outside the block is kept.

By default, Claude Code reads `CLAUDE.md` instead of `AGENTS.md` when both exist. If the repository has its own `CLAUDE.md`, the installer leaves it unchanged and prints an `ACTION REQUIRED` warning. Either merge its content into `AGENTS.md` and remove it, or import `@AGENTS.md` from it. The warning does not appear when `CLAUDE.md` already imports `@AGENTS.md` or is a symlink to `AGENTS.md`.

After updating the toolkit, rerun the installer in each project and restart your agent. Codex users should review and trust the registered project hooks with `/hooks`.

## Optional global components {#optional-global-components}

Run the independent global installer from any directory:

```bash
/path/to/core-toolkit-for-claude/install_global.sh
```

Select Claude Code or Codex CLI. Assets in `components_global/` configure the status line. The project installer does not change global configuration, and the global installer does not modify a project.

## Antigravity {#antigravity}

To use the toolkit with Antigravity (`agy`), first run `install.sh` in the target repository. Then run the Antigravity installer from your own terminal. `--dry-run` shows the planned changes without writing anything.

```bash
/path/to/core-toolkit-for-claude/agy/install_for_agy.sh --dry-run
/path/to/core-toolkit-for-claude/agy/install_for_agy.sh
```

The installer registers the toolkit skills and hooks in `~/.gemini/config/`. It also sets up a status line for Antigravity CLI unless one is already configured. Other settings are kept.

In `agy`, run `/skills reload` and check that `/skills` and `/hooks` list the toolkit entries.

To remove the toolkit entries:

```bash
/path/to/core-toolkit-for-claude/agy/install_for_agy.sh --uninstall
```

## Requirements

- Git and the agent you use
- `jq` for automatic hook configuration, the Antigravity installer, and container workers in [`/work`](./#container)
- `gh` authentication for GitHub workflows
- Docker for container workers in [`/work`](./#container) (default; pass `--no-container` to run on the host)
