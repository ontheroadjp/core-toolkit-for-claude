# 用户指南

**Core Toolkit for Claude** 是一套面向 [Claude Code](https://claude.ai/code) 和 Codex CLI 的命令规范、Codex skill、hooks 和模板，提供结构化的 AI 驱动开发工作流——从实现到文档同步、PR 发布、issue 分诊和审查响应。

## Skill

| 命令 | 用途 |
|---|---|
| `/work` | 所有开发任务的**主入口**。门控检查 → 调查 → 执行 task 流程。指定父 issue 时，会逐个实现其中 open 的子 issue（每个计划都需由你批准），并合并为一个 PR 交付，每个子 issue 保留一个提交。 |
| `/work-multi` | 在独立的 Git worktree 中执行与 `/work` 相同的流程，适合在同一仓库中同时运行多个会话。 |
| `/mtg` | 由人主导，讨论带有 `agenda` 标签的 issue。宣布结束后，会将会议记录发布到该 issue。不执行实现。 |
| `/work-multi-auto` | 显示 `/triage-issues` 给出的前五个 issue，由你选择其中一到三个，通过 `/work-multi` 实现后结束。每个计划仍需由你批准。 |
| `/work-host` | 处理单个 issue 的恢复用流程（`/work-host #123`）。不使用 Docker，从检查到合并和关闭全部在宿主机上完成。适用于常规流程无法使用或需要修复 toolkit 本身的情况。仅在你明确调用时运行，没有选项，计划仍需由你批准。 |
| `/triage-issues` | 将 open issue 与当前代码和文档核对，按实现顺序列出最多五个可以着手的 issue。不再需要的 issue 会附上依据单独列出，只关闭你批准的部分。不进行实现。 |
| `/how` | 通过阅读当前代码，说明某部分如何工作，或新代码应放在哪里。不做任何修改。 |
| `/why` | 引用 commit、PR 等记录，说明为什么是现在这样。推测会明确标注，记录中没有答案时会直接说明。不做任何修改。 |
| `/new-issue` | 可选的 `/work` 前置步骤。将模糊的想法转化为规范的 GitHub issue；多个 issue 时可将技术上的先后顺序设置为原生 `blocked_by` 依赖。不执行实现。 |
| `/review-merge` | 对 PR 进行一次不修改代码的审查，然后检查 CI、执行 squash merge、同步本地 `main` 并调用 `/close-issue`。审查者默认在只读容器中运行。如果方案由两个 AI 分别制定，则由未负责实现的一方审查；其他情况由 Antigravity CLI（`agy`）审查。如果无法使用容器，命令会给出处理方法并停止。自行调用并指定 `--no-container` 时在宿主机上运行，无法使用 `agy` 时由新的子代理负责。如果审查要求修改，独立运行时会直接结束，不合并。`/task-manager` 也会使用它，且始终在容器中运行，但 `/work` 不会直接路由到它。 |
| `/close-issue` | 关闭 issue。当父 issue 的所有子 issue 都已关闭时，会检查父 issue 的 Done Criteria，只有全部满足才关闭父 issue，然后对更上一级的父 issue 重复同样的检查。 |
| `/task` | 唯一的实现流程，不区分改动大小，由容器 worker 执行。选择 [Playbook 和原则](/zh/developer/#playbooks-and-principles)并制定方案，获批后实施变更并同步文档。 |
| `/docs-sync` | 根据实现差异更新文档，再由 `/git-pr` 创建 Ready PR。 |
| `/init-docs` | 完整重新观测和重建项目设计文档。在 `/docs-sync` 遇到 HARD STOP 时运行。 |
| `/rebuild-docs` | 诊断臃肿或过时的 `docs/`，经你批准后进行清理，并通过 `/init-docs` 重建。不会修改 `docs/L0_concept/`。 |
| `/concept-maker` | 将你批准的候选内容追加到 `docs/L0_concept/` 的概念与策略文档中，并通过 PR 合并。 |
| `skill-improvement` | 针对一个 skill 分析本机的 Claude Code 或 Codex 日志（例如 `skill-improvement work`），提出改进方案，并通过 `/work` 实现你批准的方案。 |
| `/coding-general`, `/coding-py`, `/coding-js`, `/coding-ts`, `/coding-sh`, `/coding-react`, `/coding-nextjs` | 各语言和框架的编码规范。`/task` 在修改源代码前会应用对应的规范。 |

## /work 的流程 {#work}

1. 在修改前验证输入的全部 issue。满足条件的单个 `agenda` issue 会交给 `/mtg` 进行讨论。
2. 交给 `/task-manager`，由它启动的容器 worker 按照 `/task` 进行调查并制定方案。未指定 issue 编号时，会在方案获批后创建 issue。
3. 方案获批后，worker 开始实现并同步文档。随后父代理创建 Ready PR，并通过 `/review-merge` 进行审查，最多三轮。通过后执行 squash merge 并更新本地 `main`。
4. 输入两到三个 issue 时，按输入顺序处理，每次合并后才开始下一项。`/work` 负责最终工作区清理。

## 在容器中运行 worker {#container}

`/work`、`/work-multi` 和 `/work-multi-auto` 始终在 Docker 容器中运行负责实现的 worker。默认使用 Claude Code，可通过 `--agent codex` 或 `--agent agy` 更改。worker 可以修改目标仓库，但看不到主目录中的其他内容。推送、创建 PR 和合并都在宿主机上进行。`/review-merge` 的审查者也在容器中运行，仓库为只读，且没有 GitHub 凭据。对外网络访问不受限制。

worker 会获得一个 GitHub 令牌，以便在调查时读取 PR 和 issue。请在运行 `/work` 的环境中，将 `CLAUDE_CODE_KIT_GH_READONLY_TOKEN` 设置为只读的 personal access token。如果未设置，worker 会获得宿主机 `gh` 登录的令牌及其全部权限；虽然已要求 worker 不得写入 GitHub，但没有技术手段强制执行。如果两者都不可用，worker 将在无法访问 GitHub 的情况下运行。

```text
/work #123
/work --agent codex #123
```

- 可以指定一到三个 issue 编号，也可以不指定编号，直接描述一项工作。不指定编号时，会在方案获批后创建 issue。
- 需要 Docker 和 `jq`，并且已在目标仓库中运行[项目安装脚本](./installation)。
- 支持 `/work-multi` 创建的 worktree。
- 如果无法使用容器，`/work` 会说明原因并停止，不会切换到宿主机运行。这些命令已移除 `--no-container`，指定时会在开始工作前被拒绝。
- 如需在 Docker 无法使用时修复 toolkit，请自行调用 `/work-host`。

首次使用前，在目标仓库中完成一次设置。`login` 需要在交互式终端中运行。

```bash
bash .claude/scripts/container-worker.sh build
bash .claude/scripts/container-worker.sh login
bash .claude/scripts/container-worker.sh build --agent agy
bash .claude/scripts/container-worker.sh login --agent agy
```

带 `--agent agy` 的两行用于准备 `/review-merge` 的默认审查者。如果 Codex CLI 也参与制定方案或审查，请同样使用 `--agent codex` 运行这两条命令。登录信息保存在 Docker volume 中，与宿主机的登录相互独立。需要更新镜像中的 Claude Code，或工具包更新后 Dockerfile 发生变化时，请重新运行 `build`。

如果运行结果提示容器仍然残留，请将其删除：

```bash
bash .claude/scripts/container-worker.sh stop
```

## 下一步

- [安装](./installation) — 设置符号链接和 hooks
- [配置](./configuration) — 配置 hooks 和 settings.json
