# 用户指南

**Core Toolkit for Claude** 是一套面向 [Claude Code](https://claude.ai/code) 和 Codex CLI 的命令规范、Codex skill、hooks 和模板，提供结构化的 AI 驱动开发工作流——从实现到文档同步、PR 发布、issue 分诊和审查响应。

## Skill

| 命令 | 用途 |
|---|---|
| `/work` | 所有开发任务的**主入口**。门控检查 → 调查 → 自动路由到 patch 或 task 流程。 |
| `/triage-issues` | 独立工作流，用于审查 open issue、分类 stale/unclear/ready 等状态，并整理到可通过 `/work #N` 开始的状态。 |
| `/new-issue` | 可选的 `/work` 前置步骤。将模糊的想法转化为规范的 GitHub issue；多个 issue 时可将技术上的先后顺序设置为原生 `blocked_by` 依赖。不执行实现。 |
| `/review-merge` | 单次只读 PR 审查、CI/合并前校验、squash merge、本地 `main` 同步与 `/close-issue` 调用的唯一权威定义。支持独立调用（`changes_requested` 时不编辑/不推送并保持未合并退出）及 `/task`・`/task-manager` Phase 3 调用。不由 `/work` 路由。 |
| `/close-issue` | 关闭 issue，并在每一层的所有子 issue 都已关闭时，沿 GitHub 原生父级关系向上关闭。 |
| `/patch` | *（由 /work 委托）* 无文档变更的轻量修复。方案获批 → PR → CI → squash merge，仅较大或涉及受保护文件的改动需要 AI 审查。 |
| `/patch-merge` | 对改动小且不涉及受保护文件的 patch PR，在 CI 通过后直接合并，无需 AI 审查。同时定义与 `/review-merge`、`/concept-maker` 共用的 CI、合并与同步流程。 |
| `/task` | 方案获批后实施变更，同步文档并创建 Ready PR。 |
| `/docs-sync` | 根据实现差异更新文档，再由 `/git-pr` 创建 Ready PR。 |
| `/init-docs` | 完整重新观测和重建项目设计文档。在 `/docs-sync` 遇到 HARD STOP 时运行。 |

## /work 的流程 {#work}

1. 在修改前验证输入的全部 issue。满足条件的单个 `agenda` issue 会交给 `/mtg` 进行讨论。
2. 加载一次项目上下文。明确指定实现 issue 或需要修改 `docs/` 时使用 `/task`。未指定 issue 且无需修改文档的小改动使用 `/patch`。
3. 方案获批后开始实现。`/patch` 创建 PR，CI 通过后执行 squash merge。改动较大或涉及受保护文件时会先经过 AI 审查。`/task` 先同步文档再创建 Ready PR，父代理请新子代理审查，最多三轮。通过后执行 squash merge 并更新本地 `main`。
4. 输入两到三个 issue 时，`/task-manager` 按输入顺序处理，每次合并后才开始下一项。`/work` 负责最终工作区清理。

## 下一步

- [安装](./installation) — 设置符号链接和 hooks
- [配置](./configuration) — 配置 hooks 和 settings.json
