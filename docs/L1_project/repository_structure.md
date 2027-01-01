# Repository Structure

## 観測した構造

```text
core-toolkit-for-claude/
├── AGENTS.md                        # このリポジトリ自身の project-local な AI 運用指示（管理ブロックは install.sh で同期）
├── README.md                        # 人間向け概要、インストール、利用手順
├── install.sh                       # project-local symlink・hook 登録・AGENTS.md 管理ブロック同期・旧 CLAUDE.md 移行
├── install_global.sh                # global components の独立 installer
├── agy/                             # Antigravity 連携インストーラー・hook アダプタ・statusline
├── components/                      # 対象 repository へ配布する toolkit 資産
│   ├── AGENTS.md                    # 対象 repository の AGENTS.md へ書き込む共通管理ブロック正本
│   ├── commands/                    # Claude/Codex が読む Markdown command 仕様（workflow の正本）
│   ├── container/                   # コンテナ worker のイメージ定義（Dockerfile）
│   ├── hooks/                       # Claude Code / Codex hook scripts と共有 helper（lib/）
│   ├── playbooks/                   # 作業の種類ごとの進め方（/task Phase 1 が使う）
│   ├── principles/                  # 設計判断の基準と、その選び方の索引（INDEX.md）
│   ├── scripts/                     # project-local 配布用 shell / Python scripts
│   ├── skills/                      # Claude Code / Codex skills（wrapper + 自身に手順を持つスキル）
│   └── templates/                   # issue / PR / README / AI ログ templates
├── components_global/               # ユーザー環境全体へ導入する status line 資産
├── .github/workflows/               # CI/CD 定義（deploy.yml, test.yml）
├── docs/                            # /init-docs・/docs-sync が管理する L0-L3 設計 docs と .ai/ メタデータ
├── logs/                            # AI 運用ログ（log_ai_mistakes.md, log_workflow_stops.md）と gitignore 済み machine-local ログ
├── scripts/                         # このリポジトリで使用する Python scripts
├── site/                            # VitePress documentation site
├── tests/                           # 検証 scripts（Shell tests, pytest, run-ci.sh）
└── diagnostics/                     # gitignore 済みの machine-local 一時調査ディレクトリ
```

根拠: `.gitignore`, `.github/workflows/`, `install.sh`, `install_global.sh`, `docs/.ai/repo.profile.json`

## ディレクトリ責務

### `components/commands/`

Claude Code / Codex CLI が読む Markdown command 仕様の正本を置く。`work.md` が単一・複数 issue の統一実装入口、`work-host.md` が他の workflow 仕様に依存しない復旧用の入口、`task.md` が `/work` の使う唯一の実装フロー、`task-manager.md` が 1〜3 issue の直列オーケストレーター、`task-manager-parent.md` が親 issue に固有の配送手順、`review-merge.md` が単発 read-only PR レビューと共通の merge 手順の正本を担う。全量一覧は `docs/.ai/repo.profile.json:active_commands` を正本とする。

根拠: `components/commands/work.md:1-191`, `components/commands/work-host.md:1-408`, `components/commands/task.md:1-369`, `components/commands/task-manager.md:1-303`, `components/commands/review-merge.md:1-397`

### `components/skills/`

Claude Code と Codex のスキルを置く。コマンド用の wrapper は対応する `components/commands/*.md` を正本として読み、`quality-benchmark`、`skill-improvement` と `principle-improvement` は直接呼び出し型スキルとして、`second-opinion` は `/task-manager` が使う内部向けスキルとして、自身の `SKILL.md` に手順を持つ。全量一覧は `docs/.ai/repo.profile.json:skills` を正本とする。

根拠: `components/skills/work/SKILL.md`, `components/skills/skill-improvement/SKILL.md`, `components/skills/principle-improvement/SKILL.md`, `components/skills/second-opinion/SKILL.md`, `docs/.ai/repo.profile.json:skills`

### `components/hooks/`

Claude Code / Codex hook scripts と共有 helper（`components/hooks/lib/`）を置く。hook 一覧は `docs/.ai/repo.profile.json:hooks` を正本とする。`components/hooks/lib/` には `approval-safety.sh`・`session-id.sh`・`session-paths.sh`・`workflow-status.sh` を配置する。

根拠: `docs/.ai/repo.profile.json:hooks`, `components/hooks/lib/`, `install.sh`

### `components/scripts/`

対象リポジトリへ配布する workflow 補助 shell scripts を置く。`install.sh` が `.claude/scripts/` と `.codex/scripts/` へ symlink する。ただし `require-pr-for-main.sh` は symlink せず、toolkit から直接実行する。一覧と利用例は `docs/L2_development/scripts/guides/project_scripts.md` を参照する。

根拠: `components/scripts/`, `install.sh:24-29`, `docs/L2_development/scripts/guides/project_scripts.md`

### `components/container/`

`components/scripts/container-worker.sh` がビルドする worker イメージの Dockerfile を置く。共通の `base` と、agent ごとの target（`claude`・`codex`・`agy`）に分かれる。対象リポジトリへは配布せず、スクリプトが toolkit 内の実体を参照する。

根拠: `components/container/Dockerfile`, `components/scripts/container-worker.sh`

### `components/playbooks/` と `components/principles/`

`playbooks/` に作業の種類ごとの進め方と調査・試作のモジュール、`principles/` に設計判断の基準（1原則1ファイル）と索引 `INDEX.md` を置く。`install.sh` が `.claude/` と `.codex/` の同名ディレクトリへ symlink する。`principles/LICENSE-pstack` は参考元の著作権表示とライセンス全文で、対象リポジトリへは配布しない。全量一覧は `docs/.ai/repo.profile.json` の `playbooks`・`principles` を正本とする。

根拠: `components/principles/INDEX.md`, `install.sh`, `docs/.ai/repo.profile.json`

### `components/templates/`

issue、PR、README scaffold、AI 運用ログ（ミス・停止）のテンプレート実体を置く。`install.sh` が `.claude/templates/` と `.codex/templates/` へ symlink し、commands は実行 agent に応じた installed path を参照する。

根拠: `docs/.ai/repo.profile.json:templates`, `install.sh`

### `components_global/` と `agy/`

`components_global/scripts/` は `install_global.sh` からユーザー環境全体へ導入する status line 資産を保持する（ガイド: `docs/L2_development/scripts/guides/global_scripts.md`）。`agy/` は Antigravity 向けのインストーラー・hook アダプタ・status line を保持する（ガイド: `docs/L2_development/scripts/guides/antigravity.md`）。

根拠: `install_global.sh`, `components_global/scripts/`, `agy/`

### `docs/`

`/init-docs`・`/docs-sync` が単方向投影（`implementation code -> docs/`）として管理する L0〜L3 設計 docs と `docs/.ai/` を置く。

- `docs/.ai/repo.profile.json`: 機械可読インベントリの正本。`primary_docs` は `docs/L3_implementation/specification_summary.md` と `docs/L1_project/repository_structure.md` を指す。
- `docs/L0_concept/`: 100% 人間管理のコンセプト・ポリシー。既存時は `/init-docs`・`/docs-sync` が一切変更せず、追記は `docs/.ai/l0_candidates.md` 経由で `/concept-maker` が行う。
- `docs/L1_project/` / `docs/L2_development/` / `docs/L3_implementation/`: それぞれ全体像・開発運用方針・ファイル横断の実装仕様（`specification_summary.md` およびトピック別 `intermediate-files.md`）を置く。ファイル単位の L3 doc は作成せず、ファイル局所の Why はソースコード内コメントへ残す。

根拠: `components/commands/init-docs.md:54-74`, `components/commands/docs-sync.md:15-34`, `docs/.ai/repo.profile.json`

### `logs/`

リポジトリルートの運用ログと machine-local ログの配置先。`.gitignore` で `logs/*` を一括無視しつつ、`!logs/.gitkeep`・`!logs/log_ai_mistakes.md`・`!logs/log_workflow_stops.md` のみを Git 管理対象としている。

- Git 管理対象（AI 自動追記・人間閲覧専用）: `logs/log_ai_mistakes.md`（AI ミス記録）、`logs/log_workflow_stops.md`（ワークフロー停止記録）。取り込み前の記録は、`logs/` ではなく共有 Git ディレクトリに置く（`docs/L3_implementation/intermediate-files.md`）。
- machine-local（gitignore 対象）: `logs/auto-approve/YYYY-MM.log`（blocked 判定のみ）、`logs/native-weekly/summary.jsonl`（native log 週次集計）、および退役済みログ機能の履歴ディレクトリ（`logs/access/`・`logs/token-usage/`・`logs/work-runs/`・`logs/reports/` は削除・移動せず保持）。

根拠: `.gitignore:9-13`, `components/commands/work.md:16-38`, `scripts/aggregate_native_logs.py`

### `scripts/`

このリポジトリで使用する Python スクリプトを置く（一覧・実行方法は `docs/L2_development/scripts/guides/python_scripts.md` を参照）。

根拠: `scripts/aggregate_native_logs.py`, `scripts/analyze_playbook_principles.py`, `scripts/analyze_worker_friction.py`, `scripts/lib/analyze_common.py`, `scripts/lib/container_logs.py`, `docs/L2_development/scripts/guides/python_scripts.md`

### `site/`

VitePress の公開ドキュメントサイト（en / ja / zh）を置く。`site/.vitepress/dist/` は `.gitignore` 対象の build output である。

根拠: `site/package.json:1-15`, `site/.vitepress/config.mts:1-183`, `.gitignore:20-23`

### `tests/`

Shell 検証スクリプト群と Python pytest suite、および CI・ローカル共有の検証入口 `tests/run-ci.sh` を置く（詳細: `docs/L2_development/test.md`）。

根拠: `tests/run-ci.sh:1-82`, `docs/L2_development/test.md`

## デプロイ構成

| 対象 | source | target | 方法 | 根拠 |
|---|---|---|---|---|
| Claude / Codex project-local assets | `components/{commands,hooks,playbooks,principles,scripts,skills,templates}` | `<project>/{.claude,.codex}/` | `install.sh` による symlink と hook 登録 | `install.sh` |
| Agent instructions | `components/AGENTS.md` | `<project>/AGENTS.md` | `install.sh` による管理ブロック同期・旧 `CLAUDE.md` 自動移行・shadowing 警告 | `install.sh` |
| Global statusline | `components_global/scripts/` | `~/.claude/statusline.sh`, `~/.codex/config.toml` | `install_global.sh` | `install_global.sh` |
| 公開サイト | `site/.vitepress/dist` | GitHub Pages | `.github/workflows/deploy.yml` | `.github/workflows/deploy.yml` |
