# `global/CLAUDE.md` specification

## 目的・役割

Claude Code と Codex CLI の両方に配布する AI エージェント向けの共通運用指示。`install.sh` は対象リポジトリの `CLAUDE.md` または `AGENTS.md` に管理ブロックとして書き込む。既存の内容と symlink を維持する。

## 動作と統合

workflow と skill が参照する `commands/<name>.md` は、Claude では `.claude/commands/`、Codex では `.codex/commands/` から読み、委譲先にも同じ root を渡す。テンプレートも各 agent の project-local directory を参照する。根拠: `components/CLAUDE.md:3-16`, `components/CLAUDE.md:51-57`, `install.sh:127-187`。

配布される「Custom / Command の使い分け」では、`review-merge.md` を単発 read-only レビュー（Antigravity CLI `agy` プライマリ + 新規コンテキストのサブエージェントフォールバック、issue #575）・merge・`close-issue` 呼び出しの唯一の正本（全モードでコード編集・commit・push なし）とし、`task.md` Phase 3 と `task-manager.md` Phase 3 は `review-merge.md` 呼び出しと修正・再試行の最大3回ループを担う構造を記載する（issue #573）。根拠: `components/CLAUDE.md:31-34`。

配布される「重要な設計原則」には、Phase 1 の実装中の承認済みプランからの逸脱を事後報告でなく停止・再承認で扱い（Phase 2 以降の異常とリポジトリ外操作は停止して報告、#517）、ユーザー決定を記録し、逸脱・未達を先頭で報告する原則を含む（issue #463）。根拠: `components/CLAUDE.md` 重要な設計原則。

## 変更履歴（git log より自動生成）

- 912cd0a feat(#575): use agy CLI as primary PR reviewer with sub-agent fallback
- 4181dfb feat(#573): move review-and-merge source of truth to review-merge.md (#576)
- b0c3157 feat(#550): limit the session-approved marker to the Phase 1 guard with release and amend (#551)
- 0f71da3 docs(#517): narrow deviation rule and Step 2 plan scope to Phase 1 (#523)
- 7a3ca7d feat(#519): allow /work batches with blocked-by resolved within input order (#520)
- 1883482 feat(#486): retire the hazard-scan analysis and hazard triage command (#500)
- dca08bd feat(#491): add close-issue command that closes issues and parent chains (#494)
- 49912d0 feat(#463): prevent silent deviation from the approved plan in /task (#464)
- 179997d feat(#449): add standalone /review-merge command and skill (#450)
- 1e3a4cc feat(#445): parent agent reviews and merges Ready PRs; remove git-pr-merge, review-resolve, codex-review (#446)
