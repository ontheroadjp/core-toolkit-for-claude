# 开发者文档

实现细节请见[规范摘要](./specification)，流程分支和合并步骤请见 [/work 的流程](../guide/#work)。

## 设计原则

`install.sh` 会在目标仓库中创建指向工具包资产（commands、hooks、scripts、skills、templates、playbooks、principles）的符号链接，并更新 Claude Code 和 Codex CLI 共用的 `AGENTS.md` 管理区块。如果目标仓库没有 PR 工作流，安装脚本还会生成 `.github/workflows/ci-gate.yml`。

文档采用从代码出发的单向投影模型（`implementation code -> docs/`）。`/task` 的 Phase 1 只修改代码、测试和代码内的 Why 注释，不编辑 `docs/*` 或 `README.md`。所有文档和 `docs/.ai/repo.profile.json` 的同步都由 Phase 2 的 `/docs-sync` 以 `git diff main...HEAD` 为事实依据完成。需要大范围重建时（HARD STOP），会自动以 documentation-only 模式执行 `/init-docs`，再继续同步。L0（`docs/L0_concept/`）由用户管理，向现有 L0 追加内容只能通过 `/concept-maker` 在用户明确批准后进行。

## Scripts

`components/scripts/` 提供支撑工作流的辅助脚本。除 `require-pr-for-main.sh` 外，`install.sh` 会将它们链接到两个代理各自的 `scripts/` 目录。

- `worktree-status.sh` / `link-worktree-untracked.sh`：检查工作区状态，并为 `/work-multi` 管理 untracked / ignored 路径的延迟符号链接和独立虚拟环境
- `verify-session-approved.sh` / `check-delivery-snapshot.sh`：验证 Phase 1 审批范围、生成 `session-approved`，并在 push 或创建 PR 前核对交付目标快照
- `merge-pr.sh`：从 `origin/main` 取出并执行共享合并流程（确认 `ci-gate` 通过、`--match-head-commit` squash merge、同步本地 `main`、删除已合并分支）
- `container-worker.sh`：在一次性 Docker 容器中启动、恢复和停止 `/work` 的 worker 和审查者
- `rename-thread.sh`：切换工作分支后更新 Claude Code 对话标题
- `require-pr-for-main.sh`：为目标仓库的默认分支配置要求 PR 和 `ci-gate` 的 ruleset（不由 `install.sh` 链接，直接从工具包运行）

`scripts/aggregate_native_logs.py` 按 ISO 周汇总 Claude Code 和 Codex CLI 的原生日志，并追加写入 `logs/native-weekly/summary.jsonl`。

## Template

`components/templates/` 包含 `issue.md`、`pr.md`、`readme.md` 以及两类工作流日志（`log_ai_mistakes.md`、`log_workflow_stops.md`）的模板，安装脚本会将这些 Markdown 模板链接到两个客户端各自的项目 `templates/` 目录。同时还包含 `ci-gate.yml`，当目标仓库缺少 PR 工作流时，安装脚本会将其部署为 `.github/workflows/ci-gate.yml`。

## Playbook 和原则 {#playbooks-and-principles}

`components/playbooks/` 说明新增功能（`feature`）、修复缺陷（`bugfix`）、重构（`refactoring`）以及不属于以上任何一类的改动（`general`）的推进方式。每个 Playbook 都是一个模块，会把步骤插入 Phase 1 的四项 ToDo（确认现状、拟定方案、实现、验证并提交），因此可以组合使用多个。此外还有两个与它们搭配使用的探索模块：`investigation` 在编写方案之前调查运作方式和来龙去脉；`prototype` 在仓库之外进行一次性实验，确定一个设计分歧。无论使用哪些 Playbook，审批关卡都保持不变。`components/principles/` 包含设计判断标准，每个文件一条。`/task` 在 Phase 1 读取 `principles/INDEX.md`，选择所有适用的 Playbook 和原则，并记录每个 Playbook 的适用理由以及原则所改变的判断。`/review-merge` 的审查者会根据 PR 差异独立选择适用的原则。`/task` 在修复审查意见或 CI 失败时也会再次应用原则。`/mtg` 在提出建议之前，会先阅读 L0 和与议题相关的原则。

优先顺序依次为：已确认的用户指示、必须遵守的约束（L0、安全、`coding-*`）、原则、含糊的实现备注和不成文的习惯。如果指示与原则冲突，代理会说明顾虑并提出替代方案，只有在用户确认后才按指示执行。此顺序不会解除审批关卡、禁止直接编辑 L0 的规定，也不会免除安全和隐私方面的审查意见。

安装脚本会为 Claude Code 和 Codex CLI 链接这两个目录。内容参考了 [pstack](https://github.com/backnotprop/pstack)（MIT License），但 `curate-principles` 和 `least-privilege-and-separation` 两项原则是本工具包原创的。

以下按使用场景列出各项原则。

### 设计

| 原则 | 内容 |
|---|---|
| `foundational-thinking` | 在编写逻辑之前先确定数据结构和基础；结构有缺陷时，在上游修正，而不是在下游弥补。 |
| `model-the-domain` | 把散落在条件分支中的知识，集中到一个符合业务概念的数据结构中。 |
| `boundary-discipline` | 外部输入只在系统边界验证一次并转换为内部类型，内部信任该类型。 |
| `type-system-discipline` | 用类型让非法状态无法被表达。 |
| `redesign-from-first-principles` | 不要把新需求硬加上去，而是当作一开始就存在来重新设计。 |
| `exhaust-the-design-space` | 对于代码库中没有先例的设计，先与思路不同的方案比较，再做决定。 |
| `make-operations-idempotent` | 改变状态的操作，无论执行多少次、在哪里中断，都收敛到同一正确状态。 |
| `least-privilege-and-separation` | 只授予执行主体必要的权限，默认只读；交付所需的凭据不交给执行工作的一方。 |

### 变更的推进方式

| 原则 | 内容 |
|---|---|
| `subtract-before-you-add` | 先去掉不需要的东西，再在更简单的基础上构建。 |
| `laziness-protocol` | 选择能解决问题的最小改动，不凭推测增加抽象层。 |
| `migrate-callers-then-delete-legacy-apis` | 替换内部 API 时，在同一次变更中迁移所有调用方并删除旧 API。 |
| `minimize-reader-load` | 减少读者需要追踪的层数和需要记住的状态。 |
| `build-the-lever` | 对于并非显而易见的工作，即使只做一次，也用可重复运行的脚本完成，而不是手工操作。 |
| `sequence-verifiable-units` | 把多步骤的工作拆成可以逐一验证的小单元，当前单元通过后再进入下一个。 |
| `guard-the-context-window` | 缩小阅读范围，保留结论及其依据的位置，而不是原始输出。 |
| `curate-principles` | 规则要以实际经验为依据来添加，并放在正确的位置；与现有规则重叠时，改进原有规则而不是新增。 |

### 缺陷与验证

| 原则 | 内容 |
|---|---|
| `fix-root-causes` | 修复系统最初出错的地方，而不是症状出现的地方。 |
| `attack-the-premise` | 基于同一前提的修复失败两次后，在第三次尝试之前先质疑前提。 |
| `test-behavior-not-implementation` | 测试使用者可观察到的行为，而不是内部实现细节。 |
| `prove-it-works` | 在宣布完成之前，用实际成果直接确认其有效。 |
| `encode-lessons-in-structure` | 用类型、lint、测试等机制防止重复的错误，而不是增加书面提醒。 |

## 测试与 CI

本地只运行与本次改动相关的测试和 lint，完整验证交由 CI 执行。不带参数运行 `bash tests/run-ci.sh` 会执行除 Docker 集成测试外的全部验证分组；传入分组名（`approval-hooks`、`installer-tests`、`workflow-tests`、`site-build`、`shellcheck`、`docker-integration`）可单独运行对应分组。

在 GitHub Actions（`.github/workflows/test.yml`）中，`ci-gate` 任务将 PR 的所有检查结果汇总为单个必选状态。合并前要求目标 head 提交上的 `ci-gate` 通过。
