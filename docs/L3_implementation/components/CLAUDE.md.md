# `global/CLAUDE.md` specification

## 目的・役割

Claude Code と Codex CLI の両方に配布する AI エージェント向けの共通運用指示。`install.sh` は対象リポジトリの `CLAUDE.md` または `AGENTS.md` に管理ブロックとして書き込む。既存の内容と symlink を維持する。

## 動作と統合

workflow と skill が参照する `commands/<name>.md` は、Claude では `.claude/commands/`、Codex では `.codex/commands/` から読み、委譲先にも同じ root を渡す。テンプレートも各 agent の project-local directory を参照する。根拠: `components/CLAUDE.md:3-16`, `components/CLAUDE.md:51-57`, `install.sh:127-187`。

配布される「重要な設計原則」には、承認済みプランからの逸脱を事後報告でなく停止・再承認で扱い、ユーザー決定を記録し、逸脱・未達を先頭で報告する原則を含む（issue #463）。根拠: `components/CLAUDE.md` 重要な設計原則。

## 変更履歴（git log より自動生成）

- 7d11243 feat(#420): append agent instructions to the target repo's CLAUDE.md/AGENTS.md in install.sh
