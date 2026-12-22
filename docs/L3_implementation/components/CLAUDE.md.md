# `global/CLAUDE.md` specification

## 目的・役割

Claude Code と Codex CLI の両方に配布する AI エージェント向けの共通運用指示。`install.sh` は対象リポジトリの `CLAUDE.md` または `AGENTS.md` に管理ブロックとして書き込む。既存の内容と symlink を維持する。

## 動作と統合

AI の主起点として `docs/.ai/repo.profile.json` と `docs/L3_implementation/specification_summary.md`（絞り込み読み）を示し、`README.md` は人間向け入口として起動時の強制読み込み対象から外した（issue #581）。根拠: `components/CLAUDE.md:6-9`。

workflow と skill が参照する `commands/<name>.md` および `templates/<name>.md` は、Claude では `.claude/`、Codex では `.codex/` から読み、委譲先にも同じ root を渡す。根拠: `components/CLAUDE.md:11-17`, `install.sh:127-187`。

配布される「Custom / Command の使い分け」は 1 コマンド 1 行の簡潔なルーティング表とし、詳細仕様は各 `commands/<name>.md` を正本とする（コマンド仕様内部の重複説明を排除、issue #581）。根拠: `components/CLAUDE.md:19-37`。

配布される「重要な設計原則」と「リポジトリへの操作ルール（必須）」には、L0 ユーザー管理、`/work` 必須、一時ファイル規約、resolve-then-embed、絞り込み読み検証、`/work` 対象外 git 操作確認、および Phase 1 限定の承認済みプランからの逸脱ルール（#463・#517）を簡潔に保持する。根拠: `components/CLAUDE.md:39-67`。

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
