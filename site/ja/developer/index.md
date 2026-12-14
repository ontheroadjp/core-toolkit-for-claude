# 開発者向けドキュメント

詳細は [仕様サマリ](./specification)、作業の分岐と取り込み手順は [/work の流れ](../guide/#work) を参照してください。

## 設計原則

インストーラーは対象リポジトリ内にツールキットへの symlink を作成します。`/task` が変更したソースのファイル別仕様を整え、`/docs-sync` が Git の差分を元に残りのドキュメントを同期します。広範囲の再構築が必要な場合は `/init-docs` の documentation-only モードを実行し、同期を再開します。

## Scripts

`components/scripts/` には、作業ツリーの状態、承認範囲、GitHub の操作先を検証する補助スクリプトがあります。`scripts/aggregate_native_logs.py` は各エージェントのネイティブログを週次集計します。

## Template

`components/templates/` に issue、PR、README と2種類のワークフローログのひな形があります。インストーラーが両エージェントのプロジェクト内の `templates/` に symlink します。
