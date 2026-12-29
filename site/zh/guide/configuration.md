# 配置

## Hook

如果系统安装了 `jq`，[项目安装脚本](./installation) 会将 Claude Code 的 hook 注册到 `.claude/settings.local.json`，将 Codex CLI 的 hook 注册到 `.codex/hooks.json`。安装后在 Codex CLI 中通过 `/hooks` 查看并信任这些 hook。

审批 hook 在 Claude Code 中使用 `PreToolUse`，在 Codex CLI 中使用 `PermissionRequest`。两者均使用 `PreToolUse` 注册命令防护，使用 `Stop` 清理会话。

## Hook 参考

### auto-approve-readonly.sh

对只读或易于撤销的工具调用，省去权限提示。

- 自动批准 `Read` 工具（所有输入）
- 自动批准只读 `Bash` 命令：`git status/log/diff`、`ls`、`cat`、`grep`、`fd`、`curl`（无文件下载）等
- 对于 `npm`，仅自动批准显示信息的命令，例如 `npm view` 和 `npm ls`
- 自动批准工作仓库内的文件编辑，但受保护的路径除外：`.git`、`.claude/settings.json`、`.claude/settings.local.json`、`.codex/hooks.json`、`.codex/config.toml` 和 `.mcp.json`
- 自动批准只指定工作仓库内一个路径的 `rm` 和 `rm -rf`。以这种方式删除的未提交更改和未跟踪文件无法恢复
- 自动批准工作分支上的 `git commit -m "<消息>"`，并阻止在 `main` 上执行任何 `git commit`
- 自动批准当前 `session-approved` 文件中列出的操作，但仅在工作流验证该文件之后，且内容未改变时有效
- 复合命令（`&&`、`||`、`;`、`|`）会被拆分——只有每个部分都安全才会批准
- 无法判定为安全的命令，包括 `pytest`、`npm install` 和写入重定向（`>`），按正常权限流程处理

### guard-destructive-cmd.sh

在代理执行破坏性命令之前将其阻止。检测到的命令一律阻止。如果确实需要执行，请在自己的终端中运行。

- **系统：** 对系统目录执行 `rm -rf`、向设备写入的 `dd`、`mkfs`、`wipefs`、fork bomb
- **Git 历史与分支：** `git push --force`、`git filter-branch`、`git filter-repo`、`git branch -D`、在 `main` 上执行 `git commit`
- **未提交的工作：** `git reset --hard`、`git clean -fd`、`git checkout .`、`git restore .`、`git stash drop`、`git stash clear`

### cleanup-session.sh

删除当前会话在所有仓库中的批准状态，包括 `${XDG_STATE_HOME:-$HOME/.local/state}/claude-code-kit/sessions/<session-id>/<repo-key>/session-approved`。仅当一轮以 `[workflow-status:complete]` 结束且没有仍在运行的子代理时才会删除。其他情况下停止时会保留状态，以便工作流继续。

### notify-slack.sh {#notify-slack}

通过在同一台机器上运行的通知中继（notify-server）将代理状态发送到 Slack。该中继不包含在本工具包中。如果没有令牌文件，此 hook 不执行任何操作。

| 设置 | 必需 | 说明 |
|---|---|---|
| `${XDG_CONFIG_HOME:-$HOME/.config}/notify-server/token` | 是 | 与中继共享的令牌文件（64 个小写十六进制字符） |
| `NOTIFY_PORT` | 否 | 中继的端口，默认为 `8787` |
| `TMUX_DASHBOARD_BASE_URL` | 否 | tmux 仪表板的基础 URL。在 tmux 中运行时，会在消息中添加当前窗格的链接 |

会通知以下状态：

- 需要批准，或需要回答
- 正在等待子代理
- 工作完成，或响应结束

每条消息包含简短摘要、项目名称、分支和缩短的会话 ID。被判定为包含凭据、URL、电子邮件地址或主目录路径的行不会用于摘要。

### tmux-agent-status.sh

在 tmux 窗口标题左端以表情符号前缀实时显示 AI agent 状态。在 tmux 外部运行时静默退出。

| 事件 | Claude Code | Codex CLI | 含义 |
|---|---|---|---|
| `UserPromptSubmit` | 🔵 | 🔵 | 新提示开始执行 |
| `PreToolUse` | 🔵 | 🔵 | 工具执行开始或恢复 |
| `PostToolUse` | 🔵 | 🔵 | 工具执行后 AI 仍在处理 |
| `Notification` | 🔔 / 💬 | 🔴 | Claude Code：请求输入时为 💬，权限确认及其他通知为 🔔。Codex CLI：等待许可或输入 |
| `Stop` | 🔔 / 💬 / ⏳ / ✅ | ✅ | Claude Code：🔔 等待批准，💬 等待回答，⏳ 等待子代理，✅ 完成或空闲。Codex CLI：空闲 |

## 日志 {#logs}

| 文件 | 内容 | 由 Git 跟踪 |
|---|---|---|
| `logs/log_ai_mistakes.md` | 代理在 `/work` 执行期间出现的错误 | 是 |
| `logs/log_workflow_stops.md` | 工作流的意外停止及其原因 | 是 |
| `logs/auto-approve/YYYY-MM.log` | 被 `auto-approve-readonly.sh` 阻止的操作 | 否 |
| `logs/native-weekly/summary.jsonl` | 由 `python3 scripts/aggregate_native_logs.py` 追加的每周 token 与会话汇总 | 否 |
| `logs/skill-improvement/records.jsonl` | 已批准的 `skill-improvement` 方案记录 | 否 |

代理将两个 Markdown 文件写入其正在处理的仓库。其他文件位于工具包的 checkout 中，并已被 gitignore。

## 状态栏

运行[全局安装脚本](./installation#optional-global-components)并选择 Claude Code 或 Codex CLI，即可配置对应的状态栏。
