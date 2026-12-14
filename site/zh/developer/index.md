# 开发者文档

实现细节请见[规范摘要](./specification)，流程分支和合并步骤请见 [/work 的流程](../guide/#work)。

## 设计原则

安装脚本在目标仓库中创建指向工具包的符号链接。`/task` 更新改动源码的逐文件规范，`/docs-sync` 根据 Git 差异同步其余文档。需要大范围重建时，会先以 documentation-only 模式执行 `/init-docs`，再继续同步。

## Scripts

`components/scripts/` 提供检查工作区状态、验证审批范围及核对 GitHub 交付目标的辅助脚本。`scripts/aggregate_native_logs.py` 按周汇总代理的原生日志。

## Template

`components/templates/` 包含 issue、PR、README 以及两类工作流日志的模板。安装脚本将它们链接到两个客户端各自的项目 `templates/` 目录。
