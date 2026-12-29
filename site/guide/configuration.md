# Configuration

## Hook

With `jq` available, [the project installer](./installation) registers Claude Code hooks in `.claude/settings.local.json` and Codex CLI hooks in `.codex/hooks.json`. After setup, review and trust the Codex hooks with `/hooks`.

The approval hook uses `PreToolUse` in Claude Code and `PermissionRequest` in Codex CLI. Both clients register the command guard under `PreToolUse` and cleanup under `Stop`.

## Hook Reference

### auto-approve-readonly.sh

Skips the permission prompt for tool calls that are read-only or easy to undo.

- Auto-approves the `Read` tool (all inputs)
- Auto-approves read-only `Bash` commands: `git status/log/diff`, `ls`, `cat`, `grep`, `fd`, `curl` (no file download), and more
- Auto-approves `npm` only for commands that show information, such as `npm view` and `npm ls`
- Auto-approves file edits inside the working repository, except for protected paths: `.git`, `.claude/settings.json`, `.claude/settings.local.json`, `.codex/hooks.json`, `.codex/config.toml`, and `.mcp.json`
- Auto-approves deleting a single path inside the working repository with `rm` or `rm -rf`. Uncommitted and untracked files deleted this way cannot be restored
- Auto-approves `git commit -m "<message>"` on a work branch and blocks every `git commit` on `main`
- Auto-approves operations listed in the current `session-approved` file, but only after the workflow has verified that file and while it stays unchanged
- Compound commands (`&&`, `||`, `;`, `|`) are split — approved only if every segment is safe
- Commands it does not recognize as safe, including `pytest`, `npm install`, and write redirections (`>`), go through the normal permission flow

### guard-destructive-cmd.sh

Blocks destructive commands before the agent runs them. Every command it detects is blocked. If you really need one, run it yourself in a terminal.

- **System:** `rm -rf` on system directories, `dd` to a device, `mkfs`, `wipefs`, fork bombs
- **Git history and branches:** `git push --force`, `git filter-branch`, `git filter-repo`, `git branch -D`, `git commit` on `main`
- **Uncommitted work:** `git reset --hard`, `git clean -fd`, `git checkout .`, `git restore .`, `git stash drop`, `git stash clear`

### cleanup-session.sh

Deletes the approval state of the current session for all repositories, including `${XDG_STATE_HOME:-$HOME/.local/state}/claude-code-kit/sessions/<session-id>/<repo-key>/session-approved`. It does this only when a turn ends with `[workflow-status:complete]` and no sub-agent is still running. At any other stop, the state is kept so that the workflow can continue.

### notify-slack.sh {#notify-slack}

Sends the agent's status to Slack through a notification relay (notify-server) running on the same machine. The relay is not part of this toolkit. Without the token file, the hook does nothing.

| Setting | Required | Description |
|---|---|---|
| `${XDG_CONFIG_HOME:-$HOME/.config}/notify-server/token` | Yes | File with the token shared with the relay (64 lowercase hexadecimal characters) |
| `NOTIFY_PORT` | No | Port of the relay. The default is `8787` |
| `TMUX_DASHBOARD_BASE_URL` | No | Base URL of a tmux dashboard. Inside tmux, a link to the current pane is added to the message |

It reports these states:

- Approval needed, or an answer needed
- Waiting for sub-agents
- Work complete, or response ended

Each message includes a short summary, the project name, the branch, and a shortened session ID. Lines that appear to contain credentials, URLs, email addresses, or home directory paths are left out of the summary.

### tmux-agent-status.sh

Displays real-time AI agent status as an emoji prefix on the current tmux window title. Silently exits when not running inside tmux.

| Event | Claude Code | Codex CLI | Meaning |
|---|---|---|---|
| `UserPromptSubmit` | 🔵 | 🔵 | New prompt executing |
| `PreToolUse` | 🔵 | 🔵 | Tool execution starting or resuming |
| `PostToolUse` | 🔵 | 🔵 | Agent still executing after a tool |
| `Notification` | 🔔 / 💬 | 🔴 | Claude Code: 💬 when input is requested, 🔔 for permission and other notifications. Codex CLI: permission or input needed |
| `Stop` | 🔔 / 💬 / ⏳ / ✅ | ✅ | Claude Code: 🔔 waiting for approval, 💬 waiting for an answer, ⏳ waiting for sub-agents, ✅ complete or idle. Codex CLI: idle |

## Logs {#logs}

| File | Content | Tracked in Git |
|---|---|---|
| `logs/log_ai_mistakes.md` | Mistakes made by the agent during `/work` | Yes |
| `logs/log_workflow_stops.md` | Unexpected workflow stops and their reasons | Yes |
| `logs/auto-approve/YYYY-MM.log` | Operations blocked by `auto-approve-readonly.sh` | No |
| `logs/native-weekly/summary.jsonl` | Weekly token and session totals, added by `python3 scripts/aggregate_native_logs.py` | No |
| `logs/skill-improvement/records.jsonl` | Records of approved `skill-improvement` proposals | No |

The agent writes the two Markdown files in the repository it is working on. The other files are in the toolkit checkout, where they are gitignored.

## Status Line

Use [the global installer](./installation#optional-global-components) and choose Claude Code or Codex CLI to configure the corresponding status line.
