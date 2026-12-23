# 安装

## 仓库本地工具包

在目标 Git 仓库的根目录中运行安装脚本，即可同时配置 Claude Code 和 Codex CLI。

```bash
/path/to/core-toolkit-for-claude/install.sh
```

安装脚本将 `components/` 中的项目资源链接到目标仓库的 `.claude/` 和 `.codex/`，并直接更新 `AGENTS.md` 中的托管区块（供 Claude Code v2.1.277+ 的默认 `claude-md-or-agents-md` 设置、Codex CLI 和 Antigravity 共享使用）。旧版布局（`CLAUDE.md` 配合 `AGENTS.md -> CLAUDE.md` 符号链接，或带有托管区块的 `CLAUDE.md`）会自动迁移为 `AGENTS.md`。如果仍存在独立的 `CLAUDE.md`（且未导入 `@AGENTS.md`），由于 Claude Code 默认优先读取 `CLAUDE.md` 而忽略 `AGENTS.md`，安装脚本会保留该文件并输出 `ACTION REQUIRED` 警告。更新工具包后，请在每个目标仓库重新运行安装脚本并重启代理。

## 可选的全局组件

从任意目录运行独立的全局安装器：

```bash
/path/to/core-toolkit-for-claude/install_global.sh
```

选择 Claude Code 或 Codex CLI。目前 `components_global/` 中的组件为状态栏配置；重新运行可更新旧状态栏链接。仓库安装器不修改用户目录配置，全局安装器不修改仓库。

旧版全局 hook 和链接不会自动删除，请先检查用户设置，再移除不需要的条目。Codex 用户应通过 `/hooks` 检查并信任项目 hook。

## 依赖

Git、所选代理，以及自动配置 hook 所需的 `jq`。GitHub 工作流需要 `gh` 身份验证。
