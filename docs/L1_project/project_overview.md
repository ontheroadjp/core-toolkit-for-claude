# Project Overview

## リポジトリの実態

`core-toolkit-for-claude` は、Claude Code / Codex CLI 向けの AI 開発運用ツールキットである。主な実体は Markdown のコマンド仕様、スキル定義、Claude Code / Codex hooks、補助スクリプト、共通テンプレート、作業の進め方（Playbook）と設計原則、VitePress ドキュメントサイトで構成される。

根拠: `README.md:1-15`, `components/commands/*.md`, `components/skills/*/SKILL.md`, `components/hooks/*.sh`, `components/scripts/*.sh`, `components/templates/*.md`, `components/playbooks/*.md`, `components/principles/*.md`, `site/package.json:1-15`

## 主要機能

| 領域 | 実装 | 役割 | 根拠 |
|---|---|---|---|
| 実装入口 | `components/commands/work.md` | 1〜3 issue の atomic preflight、workspace ownership、`/task-manager` への委譲、final cleanup。worker とレビュアーは必ずコンテナで動く | `components/commands/work.md:1-191` |
| 隔離 worktree 入口 | `components/commands/work-multi.md` | 並行セッション向けに標準 `git worktree add` で隔離 worktree（`<parent>/<repo>-worktree-N`）を作成し、`${SESSION_TMP_DIR}/work-dir.txt` を通じて `/work` を実行する親非依存の opt-in 入口 | `components/commands/work-multi.md:1-145` |
| open issue の選択と実装 | `components/commands/work-multi-auto.md` | `/triage-issues` が提示した上位5件からユーザーが選んだ1〜3件を、`/work-multi` へ渡して実装し、終了する入口 | `components/commands/work-multi-auto.md:1-129` |
| 復旧用のホスト実行 | `components/commands/work-host.md` | issue 1件を、確認から merge・close までホストだけで完了する独立した入口。Docker と通常経路の仕様に依存せず、toolkit の `origin/main` から取り出した資産で動く | `components/commands/work-host.md:1-408` |
| agenda 対話 | `components/commands/mtg.md` | `agenda` label の issue を、L0 と該当する原則を踏まえて人間主導で検討し、明示指示時のみ `/new-issue` へ進む | `components/commands/mtg.md:1-112` |
| 実装 | `components/commands/task.md` | 規模や docs 変更の要否にかかわらず、`/work` からのすべての実装に使う唯一のフロー。コンテナ worker が実行する（Phase 1 は実装・テスト・コード内 Why コメントのみ、Phase 2 で PR 文面の準備と `/docs-sync`、Phase 3 は新しい会話の修正 worker が、親から渡された指摘を修正） | `components/commands/task.md:1-369` |
| docs 同期 | `components/commands/docs-sync.md` | 単方向投影モデル（`implementation code -> docs/`）に従い `git diff main...HEAD` を事実として `docs/*`・`docs/.ai/repo.profile.json`・`README.md` を最小更新・commit（更新不要なら変更も commit もせず終了、HARD STOP 時は `/init-docs` documentation-only mode を自動実行） | `components/commands/docs-sync.md:1-285` |
| docs 初期化 | `components/commands/init-docs.md` | repo 再観測、local tooling 観測、repo profile 生成、L0-L3 docs 生成（既存 L0 は不変）、整合性検証、standalone 時はユーザー確認後の Ready PR・squash merge・ローカル main 取り込み | `components/commands/init-docs.md:1-452` |
| docs 再構築・整理 | `components/commands/rebuild-docs.md` | 肥大化・陳腐化した `docs/`・運用ログ・`AGENTS.md` を L0 不変保護・read-only 診断・ユーザー承認付きで整理し、`/init-docs`（documentation-only mode）へ委譲して再正規化するスタンドアロン入口 | `components/commands/rebuild-docs.md:1-170` |
| L0 昇格 | `components/commands/concept-maker.md` | `docs/.ai/l0_candidates.md` の L0 昇格候補をユーザーとの壁打ちと明示承認を経て `docs/L0_concept/` へ追記し、PR 経由で merge する唯一の経路 | `components/commands/concept-maker.md:1-98` |
| batch orchestrator | `components/commands/task-manager.md` | `/work` が検証した 1〜3 issue、または issue 番号のない1件の作業を、入力順に完全直列で実装するコンテナ worker と per-issue plan 承認を管理し、親として push・PR 作成・レビュー・merge を入力順に実行する | `components/commands/task-manager.md:1-303` |
| 親 issue の配送 | `components/commands/task-manager-parent.md` | open な sub-issue を持つ親 issue を、子ごとに承認・実装し、子ごと1コミットの1つの PR で配送する内部手順。`/work`・`/work-multi` からだけ到達する | `components/commands/task-manager-parent.md` |
| コンテナ worker | `components/scripts/container-worker.sh`, `components/container/` | `/work` のすべての実装で、対象リポジトリに範囲を限定したコンテナ内で `/task` の worker を動かす。`/review-merge` のレビュアーも読み取り専用で動かす | `components/scripts/container-worker.sh`, `components/container/Dockerfile` |
| プランの比較 | `components/skills/second-opinion/SKILL.md` | 自明でない作業で、親以外の2つの agent が独立に作ったプランを、親が比べて1つにまとめる | `components/skills/second-opinion/SKILL.md` |
| コード調査 | `components/commands/how.md`, `components/commands/why.md` | 仕組みを実コードから解説する `/how` と、設計の理由を記録から答える `/why`。どちらも read-only のスタンドアロン入口 | `components/commands/how.md`, `components/commands/why.md` |
| issue トリアージ | `components/commands/triage-issues.md`, `components/scripts/list-backlog.sh` | open issue を現状と照合し、着手できる上位5件を実装順に、不要な issue を別枠のクローズ候補として提示する。承認されたクローズだけを実行し、実装は行わない | `components/commands/triage-issues.md:1-151` |
| issue 作成 | `components/commands/new-issue.md` | アイデアから整形済み issue を作成する任意 pre-`/work` 入口 | `components/commands/new-issue.md:1-166` |
| 既存 PR レビュー・merge | `components/commands/review-merge.md` | 単発 read-only PR レビュー（プランを作り実装を担当しなかった agent、なければ Antigravity CLI `agy` を、既定では読み取り専用のコンテナで実行。単独実行の `--no-container` だけはホストで `agy` を実行し、使えなければ新規コンテキストのサブエージェントが担当）・レビュー結果の PR コメント投稿・CI/merge 前検証・squash merge・ローカル `main` 同期・merge 済みブランチの削除・`/close-issue` 呼び出しの唯一の正本。merge の手順は `/concept-maker` も使う | `components/commands/review-merge.md:1-397` |
| issue close | `components/commands/close-issue.md` | issue および全 sub-issue が closed で親の Done Criteria を満たす親 chain を close するスタンドアロン入口 | `components/commands/close-issue.md:1-136` |
| coding 原則 | `components/commands/coding-*.md` | general / py / js / ts / sh に React / Next.js framework layer を合成する汎用実装規約 | `components/commands/coding-general.md:1-59`, `components/commands/coding-react.md:1-43`, `components/commands/coding-nextjs.md:1-43` |
| Playbook と原則 | `components/playbooks/`, `components/principles/` | 作業の種類ごとの進め方と、調査・試作のモジュール（`/task` の Phase 1 が、該当するものを組み合わせて使う）と、設計判断の基準（Phase 1、Phase 3 の修正、`/review-merge` のレビュー、`/mtg` の提案、`/task-manager` のプランの比較が使う）。選び方の正本は `INDEX.md` | `components/principles/INDEX.md` |
| skills | `components/skills/*/SKILL.md` | コマンド仕様を Source of Truth として実行する wrapper skills、直接呼び出し型スキル（`skill-improvement`, `principle-improvement`）、`/task-manager` が使う `second-opinion`。全量一覧は `docs/.ai/repo.profile.json` を正本とする | `docs/.ai/repo.profile.json:skills` |
| hooks | `components/hooks/*.sh` | 自動承認、破壊的操作 guard、Slack 通知、tmux ステータス表示、セッション cleanup | `docs/.ai/repo.profile.json:hooks` |
| tests | `tests/` | hook safety・workflow contracts・installer・project scripts の Shell テストと、Python ログ集計の pytest suite。CI 共有入口は `tests/run-ci.sh` | `tests/run-ci.sh:1-82`, `docs/L2_development/test.md` |
| site | `site/` | VitePress による公開ドキュメントサイト（en / ja / zh） | `site/package.json:1-15`, `site/.vitepress/config.mts:1-183` |

## 技術スタック

- コマンド仕様: Markdown。根拠: `components/commands/*.md`
- hooks / 補助スクリプト / インストーラー: Bash（`components/hooks/*.sh`, `components/scripts/*.sh`, `components_global/scripts/*.sh`, `install.sh`, `install_global.sh`）と Python（`scripts/aggregate_native_logs.py`, `scripts/analyze_playbook_principles.py`, `scripts/analyze_worker_friction.py`, `scripts/lib/analyze_common.py`）。根拠: `install.sh:1-3`, `pyproject.toml:1-11`
- 公開サイト: VitePress + npm。根拠: `site/package.json:1-15`, `site/package-lock.json`
- CI: GitHub Actions + Node.js 24 + npm + ShellCheck。根拠: `.github/workflows/deploy.yml`, `.github/workflows/test.yml`
- 外部 CLI / runtime: `docs/.ai/repo.profile.json:external_cli_deps` を正本とする。

## エントリポイント

- AI 実装の通常の入口は `/work #x [#y] [#z]` だけである（並行セッション向け隔離 worktree 入口は `/work-multi`）。全入力を mutation 前に検証し、workspace と cleanup を所有する。根拠: `components/commands/work.md:1-191`, `components/commands/work-multi.md:1-145`
- 復旧用の入口は `/work-host #N` で、ユーザーが明示した場合だけ使う。Phase 0〜3 を自身の仕様だけで完結し、`/work`・`/task`・`/review-merge` を呼ばない。根拠: `components/commands/work-host.md:1-408`
- 実装から PR 文面の準備と `/docs-sync` までは、コンテナ worker が `/task` Phase 1〜2 で担う。push・PR 作成（`/git-pr`）は親の `/task-manager` が行い、レビュー・merge・ローカル `main` 同期・`/close-issue` は、その Phase 3 から `commands/review-merge.md` を呼び出して実行する。根拠: `components/commands/task.md:282-358`, `components/commands/task-manager.md:1-303`, `components/commands/review-merge.md:1-397`
- 任意スタンドアロン入口: `/how`・`/why`（read-only のコード調査）、`/mtg`（agenda 対話）、`/new-issue`（issue 作成）、`/triage-issues`（実装候補とクローズ候補の提示、承認されたクローズ）、`/work-multi-auto`（候補から選ばれた issue の実装。実装は `/work-multi` に委譲）、`/review-merge`（既存 PR 単発レビュー・merge）、`/close-issue`（issue / 親 chain close）、`/concept-maker`（L0 昇格候補処理）、`/init-docs`（docs 再構築）、`/rebuild-docs`（肥大化・陳腐化 docs の承認付き整理と再正規化）。
- 公開サイトと CI の共有検証入口は `bash tests/run-ci.sh`（および `site/` の `npm run docs:build`）。根拠: `tests/run-ci.sh:1-82`, `.github/workflows/deploy.yml`, `.github/workflows/test.yml`

## Workflow authority と責務分担

この repository は、workflow の開始権限と内部処理の責務を区別する。これは command か skill かという UI の違いではなく、誰がいつ workflow を開始できるかを明確にするための architecture である。

| 分類 | 役割 | 現行の例 |
|---|---|---|
| user-controlled workflow | ユーザーの明示意図で開始し、方向性・承認を伴う入口 | `/work`, `/work-multi`, `/work-multi-auto`, `/work-host`, `/mtg`, `/new-issue`, `/triage-issues`, `/review-merge`, `/close-issue`, `/concept-maker`, `/init-docs`, `skill-improvement`, `principle-improvement` |
| internal workflow / stage | 上位 workflow が定めた順序で委譲する処理 | `/task-manager`, `/task`, `second-opinion`, `/docs-sync`, `/git-pr` |
| standalone read-only investigation | ユーザーの質問に答えるだけで状態を変えず、承認を伴わない調査 | `/how`, `/why` |
| supporting capability / policy | active workflow が対象技術や状況に応じて適用する知識・規約 | `coding-*` commands と skills、playbooks、principles、hooks、templates |

Codex では各 workflow を skill wrapper で公開するが、workflow definition は対応する `components/commands/*.md` に一元化している。wrapper は現行 workflow を再解釈せず読み込む adapter であり、user-controlled workflow の開始権限を agent の自発的選択へ移すものではない。

根拠: `components/skills/work/SKILL.md:1-30`, `components/skills/task-manager/SKILL.md:1-31`, `docs/L2_development/operation_model.md`

## 依存関係

`site/package.json` は本番依存として `@fortawesome/fontawesome-free`、開発依存として `vitepress` を宣言する。lock file から `@fortawesome/fontawesome-free` は 6.7.2、`vitepress` は 1.6.4 が解決されている。Python テスト用の開発依存は `pyproject.toml` と `uv.lock` に固定されている。

根拠: `site/package.json:9-14`, `site/package-lock.json:765-766`, `site/package-lock.json:2486-2487`, `pyproject.toml`, `uv.lock`
