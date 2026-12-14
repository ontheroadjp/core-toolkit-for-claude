# 安装

## 仓库本地工具包

在目标 Git 仓库的根目录中运行安装脚本，即可同时配置 Claude Code 和 Codex CLI。

```bash
/path/to/core-toolkit-for-claude/install.sh
```

安装脚本将 `components/` 中的项目资源链接到目标仓库的 `.claude/` 和 `.codex/`，并更新 `CLAUDE.md` 中的托管区块。如果 `AGENTS.md` 不存在，则创建指向 `CLAUDE.md` 的符号链接。已有的独立文件或符号链接会保留。更新工具包后，请在每个目标仓库重新运行安装脚本并重启代理。

## 可选的全局组件

从任意目录运行独立的全局安装器：

```bash
/path/to/core-toolkit-for-claude/install_global.sh
```

选择 Claude Code 或 Codex CLI。目前 `components_global/` 中的组件为状态栏配置；重新运行可更新旧状态栏链接。仓库安装器不修改用户目录配置，全局安装器不修改仓库。

旧版全局 hook 和链接不会自动删除，请先检查用户设置，再移除不需要的条目。Codex 用户应通过 `/hooks` 检查并信任项目 hook。

## 依赖

Git、所选代理，以及自动配置 hook 所需的 `jq`。GitHub 工作流需要 `gh` 身份验证。
