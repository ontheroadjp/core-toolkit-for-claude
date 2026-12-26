---
layout: home

hero:
  name: "Core Toolkit"
  text: "Claude Code 与 Codex CLI"
  tagline: 从检查 GitHub issue 到实现、同步文档和审查 PR 的开发工具包。
  image:
    src: /hero.png
    alt: Core Toolkit for Claude
  actions:
    - theme: brand
      text: 快速开始
      link: /zh/guide/
    - theme: alt
      text: 在 GitHub 上查看
      link: https://github.com/ontheroadjp/core-toolkit-for-claude

features:
  - icon: <i class="fa-solid fa-code-branch"></i>
    title: Skill
    details: 使用 /work 实现需求、整理 issue 并遵循通用编码规范。
    link: /zh/guide/#skill
  - icon: <i class="fa-solid fa-shield-halved"></i>
    title: Hook
    details: 处理审批、清理会话，并通过 Slack 或 tmux 通知状态。
    link: /zh/guide/configuration#hook
  - icon: <i class="fa-solid fa-terminal"></i>
    title: Scripts
    details: 检查工作区状态、验证审批范围并汇总代理的原生日志。
    link: /zh/developer/#scripts
  - icon: <i class="fa-solid fa-file-lines"></i>
    title: Template
    details: 使用 issue、PR、README 和工作流日志模板。
    link: /zh/developer/#template
---

## /work 的流程 {#work}

```text
/work #123
/work #123 #456
```

1. 在修改前验证输入的全部 issue。满足条件的单个 `agenda` issue 会交给 `/mtg` 进行讨论。
2. 加载一次项目上下文。明确指定实现 issue 或需要修改 `docs/` 时使用 `/task`。未指定 issue 且无需修改文档的小改动使用 `/patch`。
3. 方案获批后开始实现。`/patch` 创建 PR，CI 通过后执行 squash merge。改动较大或涉及受保护文件时会先经过 AI 审查。`/task` 先同步文档再创建 Ready PR，父代理请新子代理审查，最多三轮。通过后执行 squash merge 并更新本地 `main`。
4. 输入两到三个 issue 时，`/task-manager` 按输入顺序处理，每次合并后才开始下一项。`/work` 负责最终工作区清理。
