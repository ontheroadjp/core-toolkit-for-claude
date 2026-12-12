# `tests/hooks/test-workflow-status.sh`

## 目的・検証範囲

`components/hooks/lib/workflow-status.sh` の `workflow_stop_state` を、Stop の payload を直接渡して検証する。外部コマンドは使わない（`jq` を使う）。

- 各状態（`approval`・`answer`・`subagent`・`complete`）が最後の非空行から読めること。末尾の空行、CRLF を含む。
- 状態行がない、メッセージが空・欠落・null・文字列でない、要約が空、未知の状態名、状態行が最後の行でない、行の途中にある、JSON が不正、payload が空の場合は `none` になること。
- 実行中・待機中の subagent が `complete` と状態行なしを `subagent` にし、`approval`・`answer` は上書きしないこと。完了済みの subagent と subagent 以外のタスクは影響しないこと。
- `jq` がない PATH では `none` になり、hook を失敗させないこと。

実行方法は [テストガイド](../../../L2_development/test.md) を参照。CI の `approval-hooks` job で実行される。

根拠: `tests/hooks/test-workflow-status.sh`, `.github/workflows/test.yml`

## 変更履歴（git log より自動生成）

- 63c5b32 fix(#539): delete session approval state only when the workflow reports complete
