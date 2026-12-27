# 开发者文档

实现细节请见[规范摘要](./specification)，流程分支和合并步骤请见 [/work 的流程](../guide/#work)。

## 设计原则

安装脚本在目标仓库中创建指向工具包的符号链接。`/task` 更新改动源码的逐文件规范，`/docs-sync` 根据 Git 差异同步其余文档。需要大范围重建时，会先以 documentation-only 模式执行 `/init-docs`，再继续同步。

## Scripts

`components/scripts/` 提供检查工作区状态、验证审批范围及核对 GitHub 交付目标的辅助脚本。`scripts/aggregate_native_logs.py` 按周汇总代理的原生日志。

## Template

`components/templates/` 包含 issue、PR、README 以及两类工作流日志的模板。安装脚本将它们链接到两个客户端各自的项目 `templates/` 目录。

## Playbook 和原则 {#playbooks-and-principles}

`components/playbooks/` 说明新增功能、修复缺陷、重构以及其他改动的推进方式。`components/principles/` 包含设计判断标准，每个文件一条。`/task` 在 Phase 1 读取 `principles/INDEX.md`，选择一个 Playbook 和适用的原则，并在方案中记录因此改变的判断。`/review-merge` 的审查者会根据 PR 差异独立选择适用的原则。`/task` 在修复审查意见或 CI 失败时也会再次应用原则。

优先顺序依次为：已确认的用户指示、必须遵守的约束（L0、安全、`coding-*`）、原则、含糊的实现备注和不成文的习惯。如果指示与原则冲突，代理会说明顾虑并提出替代方案，只有在用户确认后才按指示执行。此顺序不会解除审批关卡、禁止直接编辑 L0 的规定，也不会免除安全和隐私方面的审查意见。

安装脚本会为 Claude Code 和 Codex CLI 链接这两个目录。内容参考了 [pstack](https://github.com/backnotprop/pstack)（MIT License），但 `curate-principles` 和 `least-privilege-and-separation` 是本工具包原创的原则。

以下按使用场景列出各项原则。

### 设计

| 原则 | 内容 |
|---|---|
| `model-the-domain` | 把散落在条件分支中的知识，集中到一个符合业务概念的数据结构中。 |
| `boundary-discipline` | 外部输入只在系统边界验证一次并转换为内部类型，内部信任该类型。 |
| `type-system-discipline` | 用类型让非法状态无法被表达。 |
| `redesign-from-first-principles` | 不要把新需求硬加上去，而是当作一开始就存在来重新设计。 |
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
| `curate-principles` | 规则要以实际经验为依据来添加，并放在正确的位置；与现有规则重叠时，改进原有规则而不是新增。 |

### 缺陷与验证

| 原则 | 内容 |
|---|---|
| `fix-root-causes` | 修复系统最初出错的地方，而不是症状出现的地方。 |
| `attack-the-premise` | 基于同一前提的修复失败两次后，在第三次尝试之前先质疑前提。 |
| `test-behavior-not-implementation` | 测试使用者可观察到的行为，而不是内部实现细节。 |
| `prove-it-works` | 在宣布完成之前，用实际成果直接确认其有效。 |
| `encode-lessons-in-structure` | 用类型、lint、测试等机制防止重复的错误，而不是增加书面提醒。 |
