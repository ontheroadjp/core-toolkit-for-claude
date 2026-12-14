# agy/hooks/agy-adapter.sh

`agy/hooks.json` から起動され、Antigravity のツール呼び出しと Stop イベントを toolkit の既存フックが扱う形式へ変換する。

- `guard-destructive` は明示的なブロックと、入力の解釈や既存ガードの実行に失敗した場合に `deny` を返す。
- `auto-approve` は toolkit の承認を `auto_approve`、ブロックを `deny` に変換する。判定が空の場合は、キャッシュされた権限を尊重する `ask` を返す。
- Stop の最終応答テキストは transcript の最新の `PLANNER_RESPONSE` から取得し、tmux 状態表示、通知、セッションの片付けに渡す。

根拠: [agy/hooks/agy-adapter.sh](../../../../agy/hooks/agy-adapter.sh)
