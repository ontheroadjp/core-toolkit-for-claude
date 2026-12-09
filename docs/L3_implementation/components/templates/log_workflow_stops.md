# `components/templates/log_workflow_stops.md`

## 目的・役割

各 repository の `docs/L2_development/log_workflow_stops.md` を、ログが無い場合に最初の追記時に作成するための雛形。ワークフローが完了せず停止した場所と理由を記録する追記専用ログで、溜まった後に分析して skill を改善するために使う（issue #471）。

## 動作の概要

- 冒頭に目的、運用ルール、記録対象、固定キーのエントリ形式、語彙を持ち、末尾の `## エントリ` に AI が追記する。
- 雛形の「（まだありません…）」行は、最初の追記時に限り削除してよい。
- 運用ルール: 追記のみ。既存エントリは編集しない（`status` のみ可）。個人情報・秘密情報・ユーザー固有の絶対パスは書かない。人間は読むだけで書かない。

## 重要な設計判断

- エントリは固定キー・固定語彙にして、grep や集計で分析しやすくする。
- repository の docs 構成に依存しないよう、配置は `docs/L2_development/` に固定する。

## 統合ポイント

- 呼び出し元: `components/commands/work.md` の共有契約（`task.md`・`patch.md` が参照）。
- install: `install.sh` が `components/templates/*.md` を symlink する。

## 注意事項・既知の制限

- 作業ブランチが無い場面ではファイルに追記せず、最終報告で提案する（共有契約）。

根拠: `components/templates/log_workflow_stops.md:1-57`
