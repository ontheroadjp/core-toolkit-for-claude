# ユーザーガイド

**Core Toolkit for Claude** は [Claude Code](https://claude.ai/code) と Codex CLI 向けのコマンド仕様、Codex skill、hooks、テンプレート集です。実装からドキュメント同期・PR 公開、issue トリアージ、レビュー対応まで、構造化された AI 駆動開発ワークフローを提供します。

## Skill

| コマンド | 目的 |
|---|---|
| `/work` | 全開発タスクの**メインエントリポイント**。ゲート確認 → 調査 → task フローで実装。親 issue を指定すると、open な sub-issue を1件ずつ、プランごとに承認を得て実装し、sub-issue ごとに1コミットを残す1つの PR にまとめます。 |
| `/work-multi` | `/work` と同じ流れを専用の Git worktree 内で実行。1つのリポジトリで複数のセッションを同時に進める場合に使います。 |
| `/mtg` | `agenda` ラベル付き issue について、人間主導で議論します。終了を宣言すると議事録を issue に投稿します。実装は行いません。 |
| `/work-multi-auto` | `/triage-issues` が示した上位5件から1〜3件を選ぶと、`/work-multi` で実装して終了します。プランの承認はこれまでどおり issue ごとに行います。 |
| `/work-host` | 1件の issue を扱う復旧用の経路です（`/work-host #123`）。Docker を使わず、確認から merge・close まですべてホストで行います。通常の経路が使えないときや、toolkit 自体を修理するときに使います。明示的に呼んだときだけ動き、オプションはありません。プランの承認は必要です。 |
| `/triage-issues` | open issue を現在のコードや docs と照合し、着手できるものを実装順に最大5件示します。もう不要な issue は根拠を付けて別枠で示し、承認されたものだけをクローズします。実装は行いません。 |
| `/how` | 現在のコードを読み、仕組みや、新しい処理を置くべき場所を解説します。何も変更しません。 |
| `/why` | 現在の形になった理由を、commit や PR などの記録を引用して説明します。推測は推測と明記し、記録に答えがなければそう伝えます。何も変更しません。 |
| `/new-issue` | 任意の `/work` 前段ステップ。漠然としたアイデアを整形された GitHub issue に変換。複数 issue では技術的順序を native `blocked_by` 依存として設定可能。実装は行わない。 |
| `/review-merge` | PR を編集せずに1回レビューし、CI の確認、squash merge、ローカル `main` の同期、`/close-issue` の呼び出しまで行います。レビュアーは、既定では読み取り専用のコンテナで動きます。2つの AI がプランを作った作業では、実装しなかった方がレビューし、それ以外では Antigravity CLI（`agy`）がレビューします。コンテナを使えない場合は、対処方法を案内して停止します。自分で呼ぶときに `--no-container` を指定するとホストで動き、`agy` を使えない場合は新規サブエージェントが担当します。変更を求められた場合、単独実行では merge せずに終了します。`/task-manager` からも、必ずコンテナで使われますが、`/work` から直接は呼ばれません。 |
| `/close-issue` | issue を close します。親 issue の sub-issue がすべて closed になると、親の Done Criteria を確認し、全項目を満たす場合だけ親も close します。さらに上の親にも同じ確認を繰り返します。 |
| `/task` | 変更の規模にかかわらず使う、唯一の実装フロー。コンテナ worker が実行します。[Playbook と原則](/ja/developer/#playbooks-and-principles)を選んでプランを作り、承認後に実装と docs 同期を行います。 |
| `/docs-sync` | 実装差分からドキュメントを更新します。その後、`/git-pr` が Ready PR を作成します。 |
| `/init-docs` | プロジェクト設計ドキュメントの全再観測・再構築。`/docs-sync` が HARD STOP した際に実行。 |
| `/rebuild-docs` | 肥大化・陳腐化した `docs/` を診断し、承認を得てから整理して `/init-docs` で再構築します。`docs/L0_concept/` は変更しません。 |
| `/concept-maker` | 承認した候補を `docs/L0_concept/` のコンセプト・ポリシー文書に追記し、PR を通して取り込みます。 |
| `skill-improvement` | 1つの skill について手元の Claude Code または Codex のログを分析し（例: `skill-improvement work`）、改善案を提示します。承認した案は `/work` で実装します。 |
| `/coding-general`, `/coding-py`, `/coding-js`, `/coding-ts`, `/coding-sh`, `/coding-react`, `/coding-nextjs` | 言語・フレームワーク別のコーディング規約。`/task` はソースコードを変更する前に、該当する規約を適用します。 |

## /work の流れ {#work}

1. 変更前に指定されたすべての issue を検証します。条件を満たす単一の `agenda` issue は `/mtg` に渡し、方針を議論します。
2. `/task-manager` に渡します。起動されたコンテナ worker が、`/task` に従って調査し、プランを作ります。issue 番号がない場合は、プランの承認後に issue を作成します。
3. プランの承認後、worker が実装と docs 同期を行います。続いて親エージェントが Ready PR を作り、`/review-merge` で最大3回レビューします。承認されると squash merge し、ローカルの `main` に取り込みます。
4. 2〜3件を指定した場合は入力順に処理し、前の issue のマージ後に次を開始します。最後の作業環境の片付けは `/work` が行います。

## コンテナで worker を動かす {#container}

`/work`・`/work-multi`・`/work-multi-auto` は、実装を担当する worker を必ず Docker コンテナ内で動かします。既定は Claude Code で、`--agent codex` や `--agent agy` で変更できます。worker は対象リポジトリを変更できますが、ホームディレクトリの他の部分は見えません。push、PR 作成、merge はホスト側で行います。`/review-merge` のレビュアーも、リポジトリを読み取り専用にしたコンテナで動き、GitHub の認証情報は持ちません。外向きの通信は制限しません。

worker には、調査で PR や issue を読めるように GitHub のトークンを渡します。`/work` を動かす環境で、`CLAUDE_CODE_KIT_GH_READONLY_TOKEN` に読み取り専用の personal access token を設定してください。未設定の場合は、ホストの `gh` のトークンを、その権限のまま渡します。worker には GitHub への書き込みを禁止していますが、技術的に防ぐ仕組みはありません。どちらもなければ、GitHub を参照せずに動きます。

```text
/work #123
/work --agent codex #123
```

- issue 番号を1〜3件指定します。番号なしで1件の作業を依頼することもできます。その場合は、プランの承認後に issue を作成します。
- Docker と `jq` が必要です。対象リポジトリで[プロジェクト用インストーラー](./installation)を実行しておきます。
- `/work-multi` が作る worktree に対応しています。
- コンテナを使えない場合、`/work` は理由を示して停止します。ホストでの実行には切り替わりません。`--no-container` はこれらのコマンドから廃止され、作業を始める前に拒否されます。
- Docker を使えない状態で toolkit を修理する場合は、自分で `/work-host` を呼びます。

最初に一度、対象リポジトリで準備します。`login` は対話できる端末で実行します。

```bash
bash .claude/scripts/container-worker.sh build
bash .claude/scripts/container-worker.sh login
bash .claude/scripts/container-worker.sh build --agent agy
bash .claude/scripts/container-worker.sh login --agent agy
```

`--agent agy` の2行は `/review-merge` の既定のレビュアー用です。Codex CLI もプラン作成やレビューを担当する場合は、`--agent codex` でも両方を実行します。ログイン情報は Docker volume に保存され、ホストのログインとは独立しています。イメージ内の Claude Code を更新する場合や、ツールキットの更新で Dockerfile が変わった場合は、`build` を再実行します。

コンテナが残っていると報告された場合は、次のコマンドで削除します。

```bash
bash .claude/scripts/container-worker.sh stop
```

## 次のステップ

- [インストール](./installation) — シンボリックリンクと hooks のセットアップ
- [設定](./configuration) — hooks と settings.json の設定
