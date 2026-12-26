# 用户指南

**Core Toolkit for Claude** 是一套面向 [Claude Code](https://claude.ai/code) 和 Codex CLI 的命令规范、Codex skill、hooks 和模板，提供结构化的 AI 驱动开发工作流——从实现到文档同步、PR 发布、issue 分诊和审查响应。

## Skill

| 命令 | 用途 |
|---|---|
| `/work` | 所有开发任务的**主入口**。门控检查 → 调查 → 自动路由到 patch 或 task 流程。 |
| `/work-multi` | 在独立的 Git worktree 中执行与 `/work` 相同的流程，适合在同一仓库中同时运行多个会话。 |
| `/mtg` | 由人主导，讨论带有 `agenda` 标签的 issue。宣布结束后，会将会议记录发布到该 issue。不执行实现。 |
| `/triage-issues` | 独立工作流，用于审查 open issue、分类 stale/unclear/ready 等状态，并整理到可通过 `/work #N` 开始的状态。 |
| `/new-issue` | 可选的 `/work` 前置步骤。将模糊的想法转化为规范的 GitHub issue；多个 issue 时可将技术上的先后顺序设置为原生 `blocked_by` 依赖。不执行实现。 |
| `/review-merge` | 对 PR 进行一次不修改代码的审查，然后检查 CI、执行 squash merge、同步本地 `main` 并调用 `/close-issue`。主要审查者是 Antigravity CLI（`agy`），无法使用 `agy` 时由新的子代理负责。如果审查要求修改，独立运行时会直接结束，不合并。`/task`、`/task-manager` 和 `/patch` 也会使用它，但 `/work` 不会直接路由到它。 |
| `/close-issue` | 关闭 issue。当父 issue 的所有子 issue 都已关闭时，会检查父 issue 的 Done Criteria，只有全部满足才关闭父 issue，然后对更上一级的父 issue 重复同样的检查。 |
| `/patch` | *（由 /work 委托）* 无文档变更的轻量修复。方案获批 → PR → CI → squash merge，仅较大或涉及受保护文件的改动需要 AI 审查。 |
| `/patch-merge` | 对改动小且不涉及受保护文件的 patch PR，在 CI 通过后直接合并，无需 AI 审查。同时定义与 `/review-merge`、`/concept-maker` 共用的 CI、合并与同步流程。 |
| `/task` | 方案获批后实施变更，同步文档并创建 Ready PR。 |
| `/docs-sync` | 根据实现差异更新文档，再由 `/git-pr` 创建 Ready PR。 |
| `/init-docs` | 完整重新观测和重建项目设计文档。在 `/docs-sync` 遇到 HARD STOP 时运行。 |
| `/rebuild-docs` | 诊断臃肿或过时的 `docs/`，经你批准后进行清理，并通过 `/init-docs` 重建。不会修改 `docs/L0_concept/`。 |
| `/concept-maker` | 将你批准的候选内容追加到 `docs/L0_concept/` 的概念与策略文档中，并通过 PR 合并。 |
| `skill-improvement` | 针对一个 skill 分析本机的 Claude Code 或 Codex 日志（例如 `skill-improvement work`），提出改进方案，并通过 `/work` 实现你批准的方案。 |
| `/coding-general`, `/coding-py`, `/coding-js`, `/coding-ts`, `/coding-sh`, `/coding-react`, `/coding-nextjs` | 各语言和框架的编码规范。`/task` 在修改源代码前会应用对应的规范。 |

## /work 的流程 {#work}

1. 在修改前验证输入的全部 issue。满足条件的单个 `agenda` issue 会交给 `/mtg` 进行讨论。
2. 加载一次项目上下文。明确指定实现 issue 或需要修改 `docs/` 时使用 `/task`。未指定 issue 且无需修改文档的小改动使用 `/patch`。
3. 方案获批后开始实现。`/patch` 创建 PR，CI 通过后执行 squash merge。改动较大或涉及受保护文件时会先经过 AI 审查。`/task` 先同步文档再创建 Ready PR，父代理通过 `/review-merge` 进行审查，最多三轮。通过后执行 squash merge 并更新本地 `main`。
4. 输入两到三个 issue 时，`/task-manager` 按输入顺序处理，每次合并后才开始下一项。`/work` 负责最终工作区清理。

## 在容器中运行 worker {#container}

`/work --container` 会将负责实现的 worker 作为 Docker 容器内的 Claude Code 运行。worker 可以修改目标仓库，但看不到主目录中的其他内容，也没有 GitHub 凭据。推送、创建 PR、审查和合并都在宿主机上进行。对外网络访问不受限制。

```text
/work --container #123
/work --container
```

- 可以指定一到三个 issue 编号，也可以不指定编号，直接描述一项工作。不指定编号时，worker 会先调查，再选择 `/patch` 或 `/task`。如果选择 `/task`，会在方案获批后创建 issue。
- 需要 Docker 和 `jq`，并且已在目标仓库中运行[项目安装脚本](./installation)。
- 不支持 Git worktree，包括 `/work-multi` 会话。
- 如果无法使用容器，`/work` 会报告原因并停止，不会切换到宿主机运行。

首次使用前，在目标仓库中完成一次设置。`login` 需要在交互式终端中运行。

```bash
bash .claude/scripts/container-worker.sh build
bash .claude/scripts/container-worker.sh login
```

登录信息保存在 Docker volume 中，与宿主机的登录相互独立。需要更新镜像中的 Claude Code，或工具包更新后 Dockerfile 发生变化时，请重新运行 `build`。

如果运行结果提示容器仍然残留，请将其删除：

```bash
bash .claude/scripts/container-worker.sh stop
```

## 下一步

- [安装](./installation) — 设置符号链接和 hooks
- [配置](./configuration) — 配置 hooks 和 settings.json
