# components/hooks/notify-slack.sh specification

## 目的・役割

Claude Code と Codex の通知をローカルの notify-server に送る。Slack への転送は notify-server が行う。

根拠: `components/hooks/notify-slack.sh:1-2`, `docs/L2_development/module_guides/hooks.md`

## 動作の概要

1. `${XDG_CONFIG_HOME:-$HOME/.config}/notify-server/token` から小文字の16進数64桁の共有トークンを1行で読み取る。末尾の改行1つを許容し、NUL を含むファイルや形式不正、読み取り失敗では通知をスキップする。
2. stdin の単一の JSON オブジェクトから `hook_event_name`、`cwd`、`session_id`、`message` を取り出す。`hook_event_name` は空でない文字列を必須とし、ほかの3項目は文字列、null、省略を許容する。入力がこの形式に合わない場合は通知をスキップする。リポジトリ名、Git ブランチ、短縮セッション ID と通知内容を整形する。
3. Git 作業ツリーの最上位ディレクトリ名を、通知本文のプロジェクト名と relay の `repo` に使う。linked worktree では、共有 Git ディレクトリが `.git` ならその親の名前を使い、本体と同じ通知スレッドに送る。共有 Git ディレクトリから本体名を特定できなければ作業ツリーの最上位名を使う。Git 管理外や作業ツリーの取得に失敗した場合は `cwd` の末尾のディレクトリ名を使う。名前が空、`unknown`、空白のみ、または200文字を超える場合は `repo` キーを省く。JSON の `service` はインストール先のパスから `Claude Code` または `Codex` に設定する。
4. `TMUX_DASHBOARD_BASE_URL` が設定されていて空白を含まず、`TMUX_PANE` が `%` と数字で構成されていれば、ペイン詳細ページの URL を `text` の最終行に追加する。ベース URL の末尾の `/` を除いて `/pane/` と URL エンコード済みのペイン ID をつなぐ。たとえば、`%42` は `https://<dashboard-host>/pane/%2542` のようになる。条件を満たさない場合は、URL の行を省略する。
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

- 7c0f2c0 fix(#566): resolve Slack project names from Git checkouts
- b5a0424 fix(#533): append a plain tmux pane URL to notification text (#534)
- 8cb0b09 feat(#531): include tmux pane URL in Slack notifications (#532)
- e5ce646 feat(#505): report workflow state in Slack notifications (#506)
- 8d8d8c1 feat: send repo field from notify-slack hook (#481)
- 3cfde7d feat(#479): relay notification hooks through notify-server (#480)
- 6085a27 refactor(#422): separate project and global installation (#423)
