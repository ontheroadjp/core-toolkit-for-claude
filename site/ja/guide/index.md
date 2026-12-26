# ユーザーガイド

**Core Toolkit for Claude** は [Claude Code](https://claude.ai/code) と Codex CLI 向けのコマンド仕様、Codex skill、hooks、テンプレート集です。実装からドキュメント同期・PR 公開、issue トリアージ、レビュー対応まで、構造化された AI 駆動開発ワークフローを提供します。

## Skill

| コマンド | 目的 |
|---|---|
| `/work` | 全開発タスクの**メインエントリポイント**。ゲート確認 → 調査 → patch フローまたは task フローへ自動ルーティング。 |
| `/triage-issues` | open issue を確認し、stale / unclear / ready などへ分類して `/work #N` で着手できる状態へ整えるスタンドアロン workflow。 |
| `/new-issue` | 任意の `/work` 前段ステップ。漠然としたアイデアを整形された GitHub issue に変換。複数 issue では技術的順序を native `blocked_by` 依存として設定可能。実装は行わない。 |
| `/review-merge` | 単発（single-shot）の read-only PR レビュー・CI/merge 前検証・squash merge・ローカル `main` 同期・`/close-issue` 呼び出しの唯一の正本。standalone（`changes_requested` 時は編集・push せず未 merge で終了）と `/task`・`/task-manager` Phase 3 からの呼び出しの両方を担う。`/work` からはルーティングされない。 |
| `/close-issue` | issue を close し、各階層のすべての sub-issue が closed なら、GitHub の親 issue も順に close します。 |
| `/patch` | *(/work から委譲)* ドキュメント変更不要の軽微修正。プラン承認 → PR → CI → squash merge。大きな変更や保護対象の変更だけ AI レビューを通す。 |
| `/patch-merge` | 小さく保護対象に触れない patch の PR を、AI レビューなしで CI 成功後に merge。`/review-merge`・`/concept-maker` と共有する CI・merge・同期手順の正本。 |
| `/task` | プラン承認後に実装し、docs 同期の後に Ready PR を作成します。 |
| `/docs-sync` | 実装差分からドキュメントを更新します。その後、`/git-pr` が Ready PR を作成します。 |
| `/init-docs` | プロジェクト設計ドキュメントの全再観測・再構築。`/docs-sync` が HARD STOP した際に実行。 |

## /work の流れ {#work}

1. 変更前に指定されたすべての issue を検証します。条件を満たす単一の `agenda` issue は `/mtg` に渡し、方針を議論します。
2. プロジェクト情報を一度だけ読み込みます。実装 issue の指定がある場合、または `docs/` の変更が必要な場合は `/task`、issue 指定も docs 変更も不要な軽微修正は `/patch` に進みます。
3. プランの承認後に実装します。`/patch` は PR を作り、CI 成功後に squash merge します。変更が大きい場合や保護対象に触れる場合は AI レビューを通します。`/task` は docs 同期後に Ready PR を作り、親エージェントが新規サブエージェントで最大3回レビューします。承認されると squash merge し、ローカルの `main` に取り込みます。
4. 2〜3件を指定した場合は `/task-manager` が入力順に処理し、前の issue のマージ後に次を開始します。最後の作業環境の片付けは `/work` が行います。

## 次のステップ

- [インストール](./installation) — シンボリックリンクと hooks のセットアップ
- [設定](./configuration) — hooks と settings.json の設定
