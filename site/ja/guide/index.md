# ユーザーガイド

**Core Toolkit for Claude** は [Claude Code](https://claude.ai/code) と Codex CLI 向けのコマンド仕様、Codex skill、hooks、テンプレート集です。実装からドキュメント同期・PR 公開、issue トリアージ、レビュー対応まで、構造化された AI 駆動開発ワークフローを提供します。

## Skill

| コマンド | 目的 |
|---|---|
| `/work` | 全開発タスクの**メインエントリポイント**。ゲート確認 → 調査 → patch フローまたは task フローへ自動ルーティング。 |
| `/work-multi` | `/work` と同じ流れを専用の Git worktree 内で実行。1つのリポジトリで複数のセッションを同時に進める場合に使います。 |
| `/mtg` | `agenda` ラベル付き issue について、人間主導で議論します。終了を宣言すると議事録を issue に投稿します。実装は行いません。 |
| `/triage-issues` | open issue を確認し、stale / unclear / ready などへ分類して `/work #N` で着手できる状態へ整えるスタンドアロン workflow。 |
| `/new-issue` | 任意の `/work` 前段ステップ。漠然としたアイデアを整形された GitHub issue に変換。複数 issue では技術的順序を native `blocked_by` 依存として設定可能。実装は行わない。 |
| `/review-merge` | PR を編集せずに1回レビューし、CI の確認、squash merge、ローカル `main` の同期、`/close-issue` の呼び出しまで行います。主なレビュアーは Antigravity CLI（`agy`）で、`agy` を使えない場合は新規サブエージェントが担当します。変更を求められた場合、単独実行では merge せずに終了します。`/task`・`/task-manager`・`/patch` からも使われますが、`/work` から直接は呼ばれません。 |
| `/close-issue` | issue を close します。親 issue の sub-issue がすべて closed になると、親の Done Criteria を確認し、全項目を満たす場合だけ親も close します。さらに上の親にも同じ確認を繰り返します。 |
| `/patch` | *(/work から委譲)* ドキュメント変更不要の軽微修正。プラン承認 → PR → CI → squash merge。大きな変更や保護対象の変更だけ AI レビューを通す。 |
| `/patch-merge` | 小さく保護対象に触れない patch の PR を、AI レビューなしで CI 成功後に merge。`/review-merge`・`/concept-maker` と共有する CI・merge・同期手順の正本。 |
| `/task` | プラン承認後に実装し、docs 同期の後に Ready PR を作成します。 |
| `/docs-sync` | 実装差分からドキュメントを更新します。その後、`/git-pr` が Ready PR を作成します。 |
| `/init-docs` | プロジェクト設計ドキュメントの全再観測・再構築。`/docs-sync` が HARD STOP した際に実行。 |
| `/rebuild-docs` | 肥大化・陳腐化した `docs/` を診断し、承認を得てから整理して `/init-docs` で再構築します。`docs/L0_concept/` は変更しません。 |
| `/concept-maker` | 承認した候補を `docs/L0_concept/` のコンセプト・ポリシー文書に追記し、PR を通して取り込みます。 |
| `skill-improvement` | 1つの skill について手元の Claude Code または Codex のログを分析し（例: `skill-improvement work`）、改善案を提示します。承認した案は `/work` で実装します。 |
| `/coding-general`, `/coding-py`, `/coding-js`, `/coding-ts`, `/coding-sh`, `/coding-react`, `/coding-nextjs` | 言語・フレームワーク別のコーディング規約。`/task` はソースコードを変更する前に、該当する規約を適用します。 |

## /work の流れ {#work}

1. 変更前に指定されたすべての issue を検証します。条件を満たす単一の `agenda` issue は `/mtg` に渡し、方針を議論します。
2. プロジェクト情報を一度だけ読み込みます。実装 issue の指定がある場合、または `docs/` の変更が必要な場合は `/task`、issue 指定も docs 変更も不要な軽微修正は `/patch` に進みます。
3. プランの承認後に実装します。`/patch` は PR を作り、CI 成功後に squash merge します。変更が大きい場合や保護対象に触れる場合は AI レビューを通します。`/task` は docs 同期後に Ready PR を作り、親エージェントが `/review-merge` で最大3回レビューします。承認されると squash merge し、ローカルの `main` に取り込みます。
4. 2〜3件を指定した場合は `/task-manager` が入力順に処理し、前の issue のマージ後に次を開始します。最後の作業環境の片付けは `/work` が行います。

## コンテナで worker を動かす {#container}

`/work --container` は、実装を担当する worker を Docker コンテナ内の Claude Code として動かします。worker は対象リポジトリを変更できますが、ホームディレクトリの他の部分は見えず、GitHub の認証情報も持ちません。push、PR 作成、レビュー、merge はホスト側で行います。外向きの通信は制限しません。

```text
/work --container #123
/work --container
```

- issue 番号を1〜3件指定します。番号なしで1件の作業を依頼することもできます。その場合は worker が調査して `/patch` か `/task` を選び、`/task` ならプランの承認後に issue を作成します。
- Docker と `jq` が必要です。対象リポジトリで[プロジェクト用インストーラー](./installation)を実行しておきます。
- `/work-multi` のセッションを含む Git worktree には対応していません。
- コンテナを使えない場合、`/work` は理由を報告して停止します。ホストでの実行には切り替わりません。

最初に一度、対象リポジトリで準備します。`login` は対話できる端末で実行します。

```bash
bash .claude/scripts/container-worker.sh build
bash .claude/scripts/container-worker.sh login
```

ログイン情報は Docker volume に保存され、ホストのログインとは独立しています。イメージ内の Claude Code を更新する場合や、ツールキットの更新で Dockerfile が変わった場合は、`build` を再実行します。

コンテナが残っていると報告された場合は、次のコマンドで削除します。

```bash
bash .claude/scripts/container-worker.sh stop
```

## 次のステップ

- [インストール](./installation) — シンボリックリンクと hooks のセットアップ
- [設定](./configuration) — hooks と settings.json の設定
