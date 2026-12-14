# 配置

## Hook

如果系统安装了 `jq`，[项目安装脚本](./installation) 会将 Claude Code 的 hook 注册到 `.claude/settings.local.json`，将 Codex CLI 的 hook 注册到 `.codex/hooks.json`。安装后在 Codex CLI 中通过 `/hooks` 查看并信任这些 hook。

审批 hook 在 Claude Code 中使用 `PreToolUse`，在 Codex CLI 中使用 `PermissionRequest`。两者均使用 `PreToolUse` 注册命令防护，使用 `Stop` 清理会话。

## Hook 参考

### auto-approve-readonly.sh

消除安全的只读工具调用的权限提示。

- 自动批准 `Read` 工具（所有输入）
- 自动批准只读 `Bash` 命令：`git status/log/diff`、`ls`、`cat`、`grep`、`fd`、`curl`（无文件下载）、`npm`（无安装）、`pytest` 等
- 自动批准当前 `session-approved` 文件中列出的会话作用域写入
- 复合命令（`&&`、`||`、`;`、`|`）会被拆分——只有每个部分都安全才会批准
- 写入重定向（`>`）按正常权限流程处理

### guard-destructive-cmd.sh

在 Claude 执行危险命令之前阻止或委托给用户。

- **Level 0（立即阻止）：** 对系统目录执行 `rm -rf`、`dd`/`mkfs`、fork bomb、`git filter-branch`
- **Level 1（交给用户）：** `git push --force`、`git reset --hard`、`git clean -fd`、`git branch -D`

### Token 使用量（已移除的 `log-token-usage.sh`）

按会话记录 token 使用量的 hook 与 `/analyze-token-usage` 已移除。请改用每周聚合查看 token 趋势：`python3 scripts/aggregate_native_logs.py` 会按 ISO 周将 token 数、缓存比例、会话数和轮次追加到 `logs/native-weekly/summary.jsonl`。如果之前的安装在 `.claude/settings.local.json`（或 `.codex/hooks.json`）中注册了 `log-token-usage.sh`，请手动删除该 Stop 条目；重新运行 `install.sh` 不会删除它。

### 访问日志（已移除的 `log-access-*.sh`）

访问日志 hook（`log-access-prompt.sh`、`log-access-tool.sh`、`log-access-stop.sh`）和 `/analyze-access` 已被移除。如果之前的安装已将它们注册到 `.claude/settings.local.json`（或 `.codex/hooks.json`），请手动删除这些 UserPromptSubmit、PostToolUse 和 Stop 条目；重新运行 `install.sh` 不会删除它们。

### `logs/` 下的现有文件

`logs/` 已被 gitignore，仅存在于本机。日志系统退役后，现有文件原样保留：`logs/access/`、`logs/token-usage/`、`logs/work-runs/`、`logs/reports/` 是不再有写入方的历史数据，`logs/auto-approve/` 的过往月份可能含旧格式。任何工具都不会删除或移动它们；不再需要时请手动删除。当前输出为 `logs/auto-approve/YYYY-MM.log`（仅 blocked 判定）和 `logs/native-weekly/summary.jsonl`。

### cleanup-session.sh

在会话结束时删除 `${XDG_STATE_HOME:-$HOME/.local/state}/claude-code-kit/sessions/<session-id>/session-approved` 下当前会话的批准文件，防止批准权限延续到下一个会话或在并发会话之间混用。

### notify-slack.sh

配置后将工作流状态更新发送到 Slack。

### tmux-agent-status.sh

在 tmux 窗口标题左端以表情符号前缀实时显示 AI agent 状态。在 tmux 外部运行时静默退出。

| 事件 | 表情符号 | 含义 |
|---|---|---|
| `UserPromptSubmit` | 🔵 | 新提示开始执行 |
| `PreToolUse` | 🔵 | 工具执行开始或恢复 |
| `PostToolUse` | 🔵 | 工具执行后 AI 仍在处理 |
| `Notification` | 🔴 | 等待许可/输入 |
| `Stop` | ✅ | 空闲 |

若希望在启动时（任何 hook 触发之前）也显示 ✅，请在 `~/.zshrc` 中添加 shell 包装函数：

```bash
claude() { bash .claude/hooks/tmux-agent-status.sh ✅; command claude "$@"; }
codex()  { bash .codex/hooks/tmux-agent-status.sh ✅; command codex  "$@"; }
```

## 状态栏

运行[全局安装脚本](./installation)并选择 Claude Code 或 Codex CLI，即可配置对应的状态栏。
