# `tests/hooks/test-notify-slack.sh`

## 目的・検証範囲

curl をモックして Slack を送信せず、notify-server へ渡すフックの JSON を検証する。Claude Code と Codex の呼び出しパス、従来の入力、通常の応答終了、子エージェント待ち、明示的なワークフロー状態、HTML の `<pre>` 内に書かれた状態行の除外、実行中の子エージェントと完了状態が競合した場合の優先順位、メールアドレス・ホームディレクトリ・認識可能な認証情報を除外した後の文面（空白を正規化して判定する場合も含む）、`repo` の境界値、無効な入力を確認する。Codex の権限確認では、自動承認が許可レスポンスを維持して送信を省略し、保留が中立レスポンスを返して通知を送ることを確認する。

実行方法は [テストガイド](../../../L2_development/test.md) を参照。

承認待ちと作業完了のペイロードに、ペイン ID を URL エンコードした `pane_url` が含まれることを確認する。ペイン ID やベース URL が未設定または不正な場合は、通知を維持し、`pane_url` を省略することを確認する。

## 変更履歴（git log より自動生成）

- 1d5cef9 fix(#505): normalize summaries and ignore HTML preformatted examples
- f4dbabb fix(#505): prioritize active subagents and filter sensitive excerpts
- 9f55c57 fix(#505): resolve notification hook ShellCheck findings
- cd2fe5f feat(#505): report workflow state in Slack notifications
- 5b02509 test: notify-slack テストを CI に追加し unknown/空白ケースを補完 (#482)
- 8d8d8c1 feat: send repo field from notify-slack hook (#481)
