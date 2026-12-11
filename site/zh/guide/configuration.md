# 配置

## 注册 Hooks

将以下内容添加到 `~/.claude/settings.json` 以激活 Claude Code hooks。如果 `jq` 可用，`install.sh` 会自动完成此配置。

```json
{
  "hooks": {
    "PreToolUse": [
      {
        "matcher": "",
        "hooks": [{
          "type": "command",
          "command": "bash ~/.claude/hooks/auto-approve-readonly.sh"
        }]
      },
      {
        "matcher": "Bash",
        "hooks": [{
          "type": "command",
          "command": "bash ~/.claude/hooks/guard-destructive-cmd.sh"
        }]
      },
      {
        "matcher": "",
        "hooks": [{
          "type": "command",
          "command": "bash ~/.claude/hooks/tmux-agent-status.sh 🔵"
        }]
      }
    ],
    "UserPromptSubmit": [
      {
        "matcher": "",
        "hooks": [{
          "type": "command",
          "command": "bash ~/.claude/hooks/log-access-prompt.sh"
        }]
      },
      {
        "matcher": "",
        "hooks": [{
          "type": "command",
          "command": "bash ~/.claude/hooks/tmux-agent-status.sh 🔵"
        }]
      }
    ],
    "PostToolUse": [
      {
        "matcher": "",
        "hooks": [{
          "type": "command",
          "command": "bash ~/.claude/hooks/log-access-tool.sh"
        }]
      },
      {
        "matcher": "",
        "hooks": [{
          "type": "command",
          "command": "bash ~/.claude/hooks/tmux-agent-status.sh 🔵"
        }]
      }
    ],
    "Notification": [
      {
        "matcher": "",
        "hooks": [{
          "type": "command",
          "command": "bash ~/.claude/hooks/tmux-agent-status.sh 🔴"
        }]
      }
    ],
    "Stop": [
      {
        "matcher": "",
        "hooks": [
          { "type": "command", "command": "bash ~/.claude/hooks/log-access-stop.sh" },
          { "type": "command", "command": "bash ~/.claude/hooks/cleanup-session.sh" },
          { "type": "command", "command": "bash ~/.claude/hooks/tmux-agent-status.sh ✅" }
        ]
      }
    ]
  }
}
```

对于 Codex CLI，同样的事件结构会注册到 `~/.codex/hooks.json`，并使用 `~/.codex/hooks/*.sh` 路径。安装后请用 `/hooks` 检查并信任这些 hooks。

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

### log-access-*.sh

记录 `/work` 会话的用户提示、文件访问顺序和修改文件。

- `log-access-prompt.sh`：保存当前用户提示
- `log-access-tool.sh`：按工作流阶段跟踪 Read/Glob/Grep/Edit/Write
- `log-access-stop.sh`：在会话停止时写入待处理的访问日志

### cleanup-session.sh

在会话结束时删除 `${XDG_STATE_HOME:-$HOME/.local/state}/claude-code-kit/sessions/<session-id>/session-approved` 下当前会话的批准文件，防止批准权限延续到下一个会话或在并发会话之间混用。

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
claude() { bash ~/.claude/hooks/tmux-agent-status.sh ✅; command claude "$@"; }
codex()  { bash ~/.claude/hooks/tmux-agent-status.sh ✅; command codex  "$@"; }
```

## 状态栏

运行 `./setup_statusline.sh` 后，Claude Code 状态栏将显示：

```
CTX:35% | 5h:12%(>23:00) | 7d:41%(>06/15 23:00)
```

- **CTX** — 上下文窗口使用率
- **5h** — 5小时速率限制使用率和重置时间
- **7d** — 7天速率限制重置日期时间

速率限制数据仅对 Claude.ai Pro/Max 订阅者可用。
