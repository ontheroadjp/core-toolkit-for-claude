# `tests/hooks/test-notify-slack.sh`

## 目的・検証範囲

curl をモックして Slack を送信せず、notify-server へ渡すフックの JSON を検証する。Claude Code と Codex の呼び出しパス、従来の入力、通常の応答終了、子エージェント待ち、明示的なワークフロー状態、HTML の `<pre>` 内に書かれた状態行の除外、実行中の子エージェントと完了状態が競合した場合の優先順位、メールアドレス・ホームディレクトリ・認識可能な認証情報を除外した後の文面（空白を正規化して判定する場合も含む）、`repo` の境界値、無効な入力を確認する。Codex の権限確認では、自動承認が許可レスポンスを維持して送信を省略し、保留が中立レスポンスを返して通知を送ることを確認する。

実行方法は [テストガイド](../../../L2_development/test.md) を参照。

通常の Git 作業ツリーと linked worktree では、サブディレクトリから呼び出しても本体の名前が通知本文と `repo` に入り、linked worktree のブランチ名が本文に入ることを確認する。Git 管理外では `cwd` のディレクトリ名が両方に入ることを確認する。

承認待ちと作業完了の通知では、URL エンコード済みのペイン ID を含む URL が `text` の最終行に入ることを確認する。Node.js が使えない環境でも URL を追加する。ベース URL やペイン ID が未設定の場合、ペイン ID の形式が不正な場合、設定が複数行の場合は、URL の行を省略して通知を送ることを確認する。

## 変更履歴（git log より自動生成）

- 7c0f2c0 fix(#566): resolve Slack project names from Git checkouts
- b5a0424 fix(#533): append a plain tmux pane URL to notification text (#534)
- 8cb0b09 feat(#531): include tmux pane URL in Slack notifications (#532)
- e5ce646 feat(#505): report workflow state in Slack notifications (#506)
- 5b02509 test: notify-slack テストを CI に追加し unknown/空白ケースを補完 (#482)
- 8d8d8c1 feat: send repo field from notify-slack hook (#481)
