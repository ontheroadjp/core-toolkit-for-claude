# 開発者向けドキュメント

詳細は [仕様サマリ](./specification)、作業の分岐と取り込み手順は [/work の流れ](../guide/#work) を参照してください。

## 設計原則

`install.sh` は対象リポジトリ内にツールキット資産（commands・hooks・scripts・skills・templates・playbooks・principles）への symlink を作成し、Claude Code と Codex CLI で共有する `AGENTS.md` の管理ブロックを更新します。PR ワークフローが未導入のリポジトリでは、`.github/workflows/ci-gate.yml` も作成します。

ドキュメントはコードからの単方向投影（`implementation code -> docs/`）で管理します。`/task` の Phase 1 はコード・テスト・コード内 Why コメントの実装のみを行い、`docs/*` や `README.md` は編集しません。すべてのドキュメントと `docs/.ai/repo.profile.json` の同期は、Phase 2 の `/docs-sync` が Git の差分（`git diff main...HEAD`）を事実として担います。広範囲の再構築が必要な場合（HARD STOP）は `/init-docs` の documentation-only モードを自動実行し、同期を再開します。L0（`docs/L0_concept/`）はユーザー管理であり、既存 L0 への追記は `/concept-maker` 経由のユーザー承認後のみ行います。

## Scripts

`components/scripts/` にはワークフローを支える補助スクリプトがあります。`require-pr-for-main.sh` を除き、`install.sh` が両エージェントの `scripts/` に symlink します。

- `worktree-status.sh` / `link-worktree-untracked.sh`: 作業ツリーの状態確認と、`/work-multi` 向けの untracked・ignored パスの遅延リンクおよび仮想環境作成
- `verify-session-approved.sh` / `check-delivery-snapshot.sh`: Phase 1 の承認範囲検証・`session-approved` 生成と、push・PR 作成直前の配送先スナップショット照合
- `merge-pr.sh`: 共通の merge 手順（`origin/main` から取り出して実行し、`ci-gate` 成功確認・`--match-head-commit` squash merge・ローカル `main` 同期・merge 済みブランチ削除を実施）
- `container-worker.sh`: `/work` の worker とレビュアーを、使い捨て Docker コンテナ内で起動・再開・停止
- `rename-thread.sh`: 作業ブランチ切替後の Claude Code スレッド名更新
- `require-pr-for-main.sh`: 対象リポジトリの既定ブランチに PR と `ci-gate` を必須とする ruleset を設定（`install.sh` のリンク対象外、ツールキットから直接実行）

`scripts/aggregate_native_logs.py` は Claude Code と Codex CLI のネイティブログを ISO 週ごとに集計し、`logs/native-weekly/summary.jsonl` に追記します。

## Template

`components/templates/` に `issue.md`、`pr.md`、`readme.md` と2種類のワークフローログ（`log_ai_mistakes.md`、`log_workflow_stops.md`）のひな形があり、インストーラーが両エージェントのプロジェクト内 `templates/` に symlink します。あわせて `ci-gate.yml` を保持しており、PR ワークフローがない対象リポジトリではインストーラーが `.github/workflows/ci-gate.yml` として配置します。

## Playbook と原則 {#playbooks-and-principles}

`components/playbooks/` には、機能追加（`feature`）・不具合修正（`bugfix`）・リファクタリング（`refactoring`）・どれにも当てはまらない変更（`general`）の進め方があります。各 Playbook は、Phase 1 の4項目の ToDo（現状確認、プラン案策定、実装、検証とコミット）に手順を差し込むモジュールで、複数を組み合わせられます。これらに加えて使う、探索のためのモジュールも2つあります。`investigation` は、プランを書く前に仕組みや経緯を調べます。`prototype` は、リポジトリの外で行う使い捨ての実験で、設計の分岐を1つ決めます。どの Playbook を使っても、承認ゲートは変わりません。`components/principles/` には、設計判断の基準が1ファイルに1つずつあります。`/task` は Phase 1 で `principles/INDEX.md` を読み、該当する Playbook と原則をすべて選び、Playbook ごとの理由と、原則によって変えた判断を記録します。`/review-merge` のレビュアーは、PR の差分から該当する原則を独立に選びます。`/task` は、レビュー指摘や CI 失敗を修正するときにも原則を適用します。`/mtg` は、提案の前に L0 と論点に該当する原則を読みます。

優先順位は、確認済みのユーザー指示、必ず守る制約（L0・セキュリティ・`coding-*`）、原則、曖昧な実装メモや暗黙の慣習の順です。指示が原則とぶつかる場合、エージェントは懸念と代案を示し、ユーザーが確認した場合だけ指示に従います。承認ゲート、L0 の直接編集禁止、セキュリティ・プライバシーの指摘は、この順位では解除されません。

インストーラーは、両方のディレクトリを Claude Code と Codex CLI の両方に symlink します。内容は [pstack](https://github.com/backnotprop/pstack)（MIT License）を参考にしています。ただし、原則の `curate-principles` と `least-privilege-and-separation` はこの toolkit 独自のものです。

原則の一覧を、使う場面ごとに示します。

### 設計

| 原則 | 内容 |
|---|---|
| `foundational-thinking` | ロジックより先にデータの形と土台を決める。形の不足は下流で補わず、上流で直す。 |
| `model-the-domain` | 条件分岐に散らばった知識を、業務の概念に合う1つのデータ構造に集める。 |
| `boundary-discipline` | 外からの入力は境界で1度だけ検証して内側の型に変換し、内側ではその型を信頼する。 |
| `type-system-discipline` | 不正な状態を、型で表現できなくする。 |
| `redesign-from-first-principles` | 新しい要件は継ぎ足さず、最初からあった前提で設計し直す。 |
| `exhaust-the-design-space` | コードベースに前例のない設計は、性質の違う案と比べてから決める。 |
| `make-operations-idempotent` | 状態を変える操作は、何度実行しても、途中で止まっても、同じ正しい状態に収束させる。 |
| `least-privilege-and-separation` | 実行主体には必要な権限だけを渡し、読み取り専用から始める。配送の認証情報は、作業の担当に渡さない。 |

### 変更の進め方

| 原則 | 内容 |
|---|---|
| `subtract-before-you-add` | 先に不要なものを取り除き、単純になった土台の上に作る。 |
| `laziness-protocol` | 問題を解く最小の変更を選び、推測で抽象層を足さない。 |
| `migrate-callers-then-delete-legacy-apis` | 内部 API を置き換えるときは、同じ変更の中で全呼び出し元を移し、古い API を消す。 |
| `minimize-reader-load` | 読み手がたどる層の数と、覚えておく状態の量を減らす。 |
| `build-the-lever` | 自明でない作業は、1回きりでも手で行わず、やり直せるスクリプトにやらせる。 |
| `sequence-verifiable-units` | 複数の手順からなる作業は、確かめられる小さな単位に分け、今の単位が通ってから次へ進む。 |
| `guard-the-context-window` | 読む範囲を絞り、生の出力ではなく、結論と根拠の場所を残す。 |
| `curate-principles` | ルールは実際の経験を根拠に足し、正しい場所に置く。既存と重なるなら、増やさずに磨く。 |

### 不具合と検証

| 原則 | 内容 |
|---|---|
| `fix-root-causes` | 症状が出た場所ではなく、最初に間違えた場所を直す。 |
| `attack-the-premise` | 同じ前提の修正が2回失敗したら、3回目の前に前提を疑う。 |
| `test-behavior-not-implementation` | 内部の実装ではなく、利用者から見える振る舞いをテストする。 |
| `prove-it-works` | 完了を宣言する前に、実際の成果物で動作を確かめる。 |
| `encode-lessons-in-structure` | 繰り返すミスは、注意書きを増やさず、型・lint・テストなどの仕組みで防ぐ。 |

## テストと CI

ローカルでは変更に関連するテストと lint を実行し、全検証は CI に任せます。`bash tests/run-ci.sh` は Docker が必要な統合テストを除く全検証グループを実行します。グループ名（`approval-hooks`・`installer-tests`・`workflow-tests`・`site-build`・`shellcheck`・`docker-integration`）を引数に渡すと個別に実行できます。

GitHub Actions（`.github/workflows/test.yml`）では、`ci-gate` ジョブが PR のすべてのチェック結果を1つに集約します。マージには対象 head での `ci-gate` 成功が必須です。
