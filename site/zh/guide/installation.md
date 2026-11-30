# 安装

## 仓库本地工具包

在目标 Git 仓库根目录运行以下命令，并选择 Claude Code 或 Codex CLI：

```bash
/path/to/core-toolkit-for-claude/install.sh
```

安装器将 `components/` 中的资源链接到目标仓库的 `.claude/` 或 `.codex/`，并将共享指令作为受管理区块写入 `CLAUDE.md` 或 `AGENTS.md`，保留原有内容。更新工具包后，在每个目标仓库中重新运行安装器以更新旧链接，然后重启代理。

## 可选的全局组件

从任意目录运行独立的全局安装器：

```bash
/path/to/core-toolkit-for-claude/install_global.sh
```

选择 Claude Code、Codex CLI 或 Agy。目前 `components_global/` 中的组件为状态栏配置；重新运行可更新旧状态栏链接。仓库安装器不修改用户目录配置，全局安装器不修改仓库。

旧版全局 hook 和链接不会自动删除，请先检查用户设置，再移除不需要的条目。Codex 用户应通过 `/hooks` 检查并信任项目 hook。

## 依赖

Git、所选代理，以及自动配置 hook 所需的 `jq`。GitHub 工作流需要 `gh` 身份验证。
