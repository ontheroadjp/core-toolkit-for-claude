# 開発者向けドキュメント

詳細は [仕様サマリ](./specification)、作業の分岐と取り込み手順は [/work の流れ](../guide/#work) を参照してください。

## 設計原則

インストーラーは対象リポジトリ内にツールキットへの symlink を作成します。`/task` が変更したソースのファイル別仕様を整え、`/docs-sync` が Git の差分を元に残りのドキュメントを同期します。広範囲の再構築が必要な場合は `/init-docs` の documentation-only モードを実行し、同期を再開します。

## Scripts

`components/scripts/` には、作業ツリーの状態、承認範囲、GitHub の操作先を検証する補助スクリプトがあります。`scripts/aggregate_native_logs.py` は各エージェントのネイティブログを週次集計します。

## Template

`components/templates/` に issue、PR、README と2種類のワークフローログのひな形があります。インストーラーが両エージェントのプロジェクト内の `templates/` に symlink します。

## Playbook と原則 {#playbooks-and-principles}

`components/playbooks/` には、機能追加・不具合修正・リファクタリング・その他の変更の進め方があります。`components/principles/` には、設計判断の基準が15個、1ファイルに1つずつあります。`/task` は Phase 1 で `principles/INDEX.md` を読み、Playbook を1つと該当する原則を選び、それによって変えた判断をプランに記録します。ユーザーの指示、issue、対象リポジトリの規則は、原則より優先されます。

インストーラーは、両方のディレクトリを Claude Code と Codex CLI の両方に symlink します。内容は [pstack](https://github.com/backnotprop/pstack)（MIT License）を参考にしています。
