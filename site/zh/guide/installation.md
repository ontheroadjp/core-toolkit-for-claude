# 安装

## 仓库本地工具包

在目标 Git 仓库的根目录中运行安装脚本，即可同时配置 Claude Code 和 Codex CLI。

```bash
/path/to/core-toolkit-for-claude/install.sh
```

安装脚本将 `components/` 中的项目资源以符号链接的形式放入 `.claude/` 和 `.codex/`，并在 `AGENTS.md` 中添加或更新托管区块。Claude Code（v2.1.277+ 的默认设置 `claude-md-or-agents-md`）、Codex CLI 和 Antigravity 都会读取 `AGENTS.md`。区块以外的内容会保留。

默认情况下，如果两个文件同时存在，Claude Code 会读取 `CLAUDE.md` 而不是 `AGENTS.md`。如果仓库有自己的 `CLAUDE.md`，安装脚本不会修改它，而是输出 `ACTION REQUIRED` 警告。请将其内容合并到 `AGENTS.md` 后删除 `CLAUDE.md`，或在 `CLAUDE.md` 中导入 `@AGENTS.md`。如果 `CLAUDE.md` 已导入 `@AGENTS.md`，或是指向 `AGENTS.md` 的符号链接，则不会显示警告。

更新工具包后，请在每个目标仓库重新运行安装脚本并重启代理。Codex 用户应通过 `/hooks` 检查并信任已注册的项目 hook。

## 可选的全局组件 {#optional-global-components}

从任意目录运行独立的全局安装脚本：

```bash
/path/to/core-toolkit-for-claude/install_global.sh
```

选择 Claude Code 或 Codex CLI。`components_global/` 中的资源用于配置状态栏。项目安装脚本不修改全局配置，全局安装脚本不修改仓库。

## Antigravity {#antigravity}

要在 Antigravity（`agy`）中使用工具包，请先在目标仓库中运行 `install.sh`，然后在自己的终端中运行 Antigravity 安装脚本。`--dry-run` 只显示计划的更改，不写入任何内容。

```bash
/path/to/core-toolkit-for-claude/agy/install_for_agy.sh --dry-run
/path/to/core-toolkit-for-claude/agy/install_for_agy.sh
```

安装脚本将工具包的 skill 和 hook 注册到 `~/.gemini/config/`。如果 Antigravity CLI 尚未配置状态栏，也会一并配置。其他设置会保留。

在 `agy` 中运行 `/skills reload`，并确认 `/skills` 和 `/hooks` 中列出了工具包的条目。

要移除工具包的条目：

```bash
/path/to/core-toolkit-for-claude/agy/install_for_agy.sh --uninstall
```

## 依赖

- Git 和所使用的代理
- `jq`：用于自动配置 hook、Antigravity 安装脚本和 [`/work` 容器 worker](./#container)
- `gh` 身份验证：用于 GitHub 工作流
- Docker：用于 [`/work` 容器 worker](./#container)（默认；指定 `--no-container` 在宿主机运行）
