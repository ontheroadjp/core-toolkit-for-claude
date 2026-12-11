# components/hooks/notify-slack.sh specification

## 目的・役割

Claude Code と Codex の通知をローカルの notify-server に送る。Slack への転送は notify-server が行う。

根拠: `components/hooks/notify-slack.sh:1-2`, `docs/L2_development/module_guides/hooks.md`

## 動作の概要

1. `${XDG_CONFIG_HOME:-$HOME/.config}/notify-server/token` から小文字の16進数64桁の共有トークンを1行で読み取る。末尾の改行1つを許容し、NUL を含むファイルや形式不正、読み取り失敗では通知をスキップする。
2. stdin の単一の JSON オブジェクトから `hook_event_name`、`cwd`、`session_id`、`message` を取り出す。`hook_event_name` は空でない文字列を必須とし、ほかの3項目は文字列、null、省略を許容する。入力がこの形式に合わない場合は通知をスキップする。リポジトリ名、Git ブランチ、短縮セッション ID と通知内容を整形する。
3. インストール先のパスから `service` を `Claude Code` または `Codex` とし、整形した `text` と、`cwd` 末尾のディレクトリ名を `repo` として JSON で送る。ディレクトリ名が空、`unknown`、空白のみ、または200文字を超える場合は、notify-server が 400 を返さないよう `repo` キー自体を送らない。`repo` は Slack 本文には含まれず、サーバー側の `logs/relay.jsonl` に記録される。
4. `TMUX_DASHBOARD_BASE_URL` と `TMUX_PANE` が有効なら、ペイン詳細ページの URL を `pane_url` に含める。ベース URL に `/pane/` と URL エンコード済みのペイン ID を追加する。たとえば、`%42` は `https://<dashboard-host>/pane/%2542` のようになる。ベース URL は HTTP(S) のオリジンと任意のパスを指定できる。認証情報、クエリ、フラグメントは使用できない。いずれかの値が未設定または不正な場合は、`pane_url` を省略する。
5. `127.0.0.1` の `/notify` に Bearer トークン付きで POST する。ポートは `NOTIFY_PORT` で指定でき、既定値は `8787`。

根拠: `components/hooks/notify-slack.sh`

## 通知内容

- `Notification` の `permission_prompt` は承認待ち、`elicitation_dialog`・`elicitation_url_dialog`・`agent_needs_input` は回答待ちになる。その他の種類や種別のない旧入力は一般通知にする。
- Codex の `PermissionRequest` で同梱の自動承認フックが通常の許可フローへ委ねる場合、承認待ちを通知する。本文には操作名と対応手順を入れる。
- `Stop` では最後の応答の最終行にある `[workflow-status:<状態>] <短い説明>` を読む。状態は `approval`、`answer`、`subagent`、`complete`。この形式は [work.md](../commands/work.md) のワークフローに従う。Markdown のコードブロック、HTML の `<pre>`、引用にある例は状態として扱わない。
- Claude Code の `background_tasks` に `running` / `pending` の `subagent` があれば、明示的な完了状態より子エージェント待ちを優先する。明示的な状態も稼働中の子エージェントもなければ、応答終了とする。最終応答の文面が利用できない場合は定型文を使う。
- 通知本文は1行、最大180 Unicode 文字に整形し、Slack のメンション構文をエスケープする。自由文と明示的な状態行の説明は空白と制御文字を正規化してから、URL、メールアドレス、ホームディレクトリ、認証情報を示す語や認識できるキー形式を含む行を除外する。Markdown のコードブロック、HTML の `<pre>`、引用は抜粋の候補からも除外する。表示できる文がなければ状態ごとの定型文を使う。形式に一致しない値はこのフィルターを通過し得る。

## 統合ポイント

- Claude Code・Codex の `Stop`、利用できる CLI の `Notification` で実行する。Codex では同じディレクトリにある auto-approve-readonly hook から権限確認時にも実行する。
- notify-server とフックが同じトークンファイルを参照する。Slack Webhook URL は notify-server 側で設定する。

## 注意事項・既知の制限

- トークンはファイルディスクリプターで curl に渡す。curl のユーザー設定とプロキシを無効にし、送信先をループバックに固定する。
- フックは通知送信を最大10秒待つ。中継サーバーに到達できない場合やサーバーがエラーを返した場合も、フックは正常終了する。

## 変更履歴（git log より自動生成）

- 1d5cef9 fix(#505): normalize summaries and ignore HTML preformatted examples
- f4dbabb fix(#505): prioritize active subagents and filter sensitive excerpts
- 9f55c57 fix(#505): resolve notification hook ShellCheck findings
- cd2fe5f feat(#505): report workflow state in Slack notifications
- 8d8d8c1 feat: send repo field from notify-slack hook (#481)
- 3cfde7d feat(#479): relay notification hooks through notify-server (#480)
- 6085a27 refactor(#422): separate project and global installation (#423)
