# 开发者文档

实现细节请见[规范摘要](./specification)，流程分支和合并步骤请见 [/work 的流程](../guide/#work)。

## 设计原则

安装脚本在目标仓库中创建指向工具包的符号链接。`/task` 更新改动源码的逐文件规范，`/docs-sync` 根据 Git 差异同步其余文档。需要大范围重建时，会先以 documentation-only 模式执行 `/init-docs`，再继续同步。

## Scripts

`components/scripts/` 提供检查工作区状态、验证审批范围及核对 GitHub 交付目标的辅助脚本。`scripts/aggregate_native_logs.py` 按周汇总代理的原生日志。

## Template

`components/templates/` 包含 issue、PR、README 以及两类工作流日志的模板。安装脚本将它们链接到两个客户端各自的项目 `templates/` 目录。

## Playbook 和原则 {#playbooks-and-principles}

`components/playbooks/` 说明新增功能、修复缺陷、重构以及其他改动的推进方式。`components/principles/` 包含 15 条设计判断标准，每个文件一条。`/task` 在 Phase 1 读取 `principles/INDEX.md`，选择一个 Playbook 和适用的原则，并在方案中记录因此改变的判断。用户的指示、issue 和目标仓库的规则优先于这些原则。

安装脚本会为 Claude Code 和 Codex CLI 链接这两个目录。内容参考了 [pstack](https://github.com/backnotprop/pstack)（MIT License）。
