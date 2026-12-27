# 開発者向けドキュメント

詳細は [仕様サマリ](./specification)、作業の分岐と取り込み手順は [/work の流れ](../guide/#work) を参照してください。

## 設計原則

インストーラーは対象リポジトリ内にツールキットへの symlink を作成します。`/task` が変更したソースのファイル別仕様を整え、`/docs-sync` が Git の差分を元に残りのドキュメントを同期します。広範囲の再構築が必要な場合は `/init-docs` の documentation-only モードを実行し、同期を再開します。

## Scripts

`components/scripts/` には、作業ツリーの状態、承認範囲、GitHub の操作先を検証する補助スクリプトがあります。`scripts/aggregate_native_logs.py` は各エージェントのネイティブログを週次集計します。

## Template

`components/templates/` に issue、PR、README と2種類のワークフローログのひな形があります。インストーラーが両エージェントのプロジェクト内の `templates/` に symlink します。

## Playbook と原則 {#playbooks-and-principles}

`components/playbooks/` には、機能追加・不具合修正・リファクタリング・その他の変更の進め方があります。`components/principles/` には、設計判断の基準が、1ファイルに1つずつあります。`/task` は Phase 1 で `principles/INDEX.md` を読み、Playbook を1つと該当する原則を選び、それによって変えた判断をプランに記録します。`/review-merge` のレビュアーは、PR の差分から該当する原則を独立に選びます。`/task` は、レビュー指摘や CI 失敗を修正するときにも原則を適用します。

優先順位は、確認済みのユーザー指示、必ず守る制約（L0・セキュリティ・`coding-*`）、原則、曖昧な実装メモや暗黙の慣習の順です。指示が原則とぶつかる場合、エージェントは懸念と代案を示し、ユーザーが確認した場合だけ指示に従います。承認ゲート、L0 の直接編集禁止、セキュリティ・プライバシーの指摘は、この順位では解除されません。

インストーラーは、両方のディレクトリを Claude Code と Codex CLI の両方に symlink します。内容は [pstack](https://github.com/backnotprop/pstack)（MIT License）を参考にしています。ただし、`curate-principles` と `least-privilege-and-separation` はこの toolkit 独自の原則です。

原則の一覧を、使う場面ごとに示します。

### 設計

| 原則 | 内容 |
|---|---|
| `model-the-domain` | 条件分岐に散らばった知識を、業務の概念に合う1つのデータ構造に集める。 |
| `boundary-discipline` | 外からの入力は境界で1度だけ検証して内側の型に変換し、内側ではその型を信頼する。 |
| `type-system-discipline` | 不正な状態を、型で表現できなくする。 |
| `redesign-from-first-principles` | 新しい要件は継ぎ足さず、最初からあった前提で設計し直す。 |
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
| `curate-principles` | ルールは実際の経験を根拠に足し、正しい場所に置く。既存と重なるなら、増やさずに磨く。 |

### 不具合と検証

| 原則 | 内容 |
|---|---|
| `fix-root-causes` | 症状が出た場所ではなく、最初に間違えた場所を直す。 |
| `attack-the-premise` | 同じ前提の修正が2回失敗したら、3回目の前に前提を疑う。 |
| `test-behavior-not-implementation` | 内部の実装ではなく、利用者から見える振る舞いをテストする。 |
| `prove-it-works` | 完了を宣言する前に、実際の成果物で動作を確かめる。 |
| `encode-lessons-in-structure` | 繰り返すミスは、注意書きを増やさず、型・lint・テストなどの仕組みで防ぐ。 |
