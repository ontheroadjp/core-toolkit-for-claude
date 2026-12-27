# Consistency Checks

この文書は、`/init-docs` Phase 4 および `/docs-sync` で確認する整合性チェックの観点と正本の対応関係を定義する。具体的なファイル・コマンドの全量インベントリは `docs/.ai/repo.profile.json` を正本とし、ここには変動しやすい件数スナップショットや実行ログを置かない。

## 1. docs → 実体

- **ファイルパス / ディレクトリパス**: `docs/` および `README.md` に記載されたすべてのパスが実在すること（大文字小文字を含む）。ファイル単位の L3 doc（`docs/L3_implementation/<source-path>.md`）や旧 `docs/L2_development/log_*` が残存していないこと。
- **コマンド / スキル / フック / テンプレート / Playbook / 原則**: `components/commands/*.md`、`components/skills/*/SKILL.md`、`components/hooks/*.sh`、`components/templates/*.md`、`components/playbooks/*.md`、`components/principles/*.md` の実体一覧が `docs/.ai/repo.profile.json` と一致すること。
- **ドキュメント配置方針**: `README.md` はリポジトリルートにのみ置き、詳細ドキュメントは `docs/` 配下に集約されていること（`tests/commands/test-workflow-contracts.sh` でも静的検査する）。

根拠: `docs/.ai/repo.profile.json`, `AGENTS.md`, `tests/commands/test-workflow-contracts.sh`

## 2. `docs/.ai/repo.profile.json` ↔ `docs/`

- `doc_roots` が `docs/` 配下の 4 レイヤ（`L0_concept`・`L1_project`・`L2_development`・`L3_implementation`）と一致すること。
- `primary_docs.investigation`（`docs/L3_implementation/specification_summary.md`）と `primary_docs.structure`（`docs/L1_project/repository_structure.md`）が実在すること。
- `commands` に定義された主要コマンドが `docs/L2_development/{operation_model,cicd,test}.md` または `docs/L2_development/scripts/guides/` のいずれかで説明されていること。

根拠: `docs/.ai/repo.profile.json`, `components/commands/init-docs.md:255-266`

## 3. CI 定義との整合性

- `.github/workflows/{deploy,test}.yml` が呼び出す `tests/run-ci.sh` の各グループと、`docs/L2_development/cicd.md`・`docs/L2_development/test.md`・`docs/.ai/repo.profile.json:ci` の記述が一致すること（`docker-integration` は引数なしの実行に含まれない）。
- `test.yml` の `ci-gate` 以外の全ジョブが `ci-gate` の `needs` に含まれ、PR で起動する workflow が `test.yml` だけであること（`tests/commands/test-workflow-contracts.sh` でも静的検査する）。
- CI 定義を最優先の事実として扱い、ズレがあれば docs 側を修正する。

根拠: `.github/workflows/`, `tests/run-ci.sh`, `docs/L2_development/cicd.md`, `docs/L2_development/test.md`

## 4. README / AGENTS.md / `logs/`

- `README.md` が `components/templates/readme.md` の必須セクション（`## Features`、`## Installation`、`## Usage`、`## Design Principles`）を持ち、実体と矛盾しないこと。
- `AGENTS.md` の管理ブロックが `components/AGENTS.md`（`./install.sh` 生成結果）と一致し、旧 `CLAUDE.md` が残存していないこと。
- `logs/log_ai_mistakes.md` と `logs/log_workflow_stops.md` がリポジトリルート `logs/` に配置され、`.gitignore` の否定パターンで Git 追跡対象であること。
- `docs/L0_concept/` は既存時に `/init-docs`・`/docs-sync` から変更されていないこと。

根拠: `components/templates/readme.md`, `install.sh`, `.gitignore:9-13`, `components/commands/init-docs.md:176-189,299-355`
