# components/hooks/notify-slack.sh specification

## 目的・役割

Claude Code と Codex の通知をローカルの notify-server に送る。Slack への転送は notify-server が行う。

根拠: `components/hooks/notify-slack.sh:1-2`, `docs/L2_development/module_guides/hooks.md`

## 動作の概要

1. `${XDG_CONFIG_HOME:-$HOME/.config}/notify-server/token` から小文字の16進数64桁の共有トークンを1行で読み取る。末尾の改行1つを許容し、NUL を含むファイルや形式不正、読み取り失敗では通知をスキップする。
2. stdin の単一の JSON オブジェクトから `hook_event_name`、`cwd`、`session_id`、`message` を取り出す。`hook_event_name` は空でない文字列を必須とし、ほかの3項目は文字列、null、省略を許容する。入力がこの形式に合わない場合は通知をスキップする。リポジトリ名、Git ブランチ、短縮セッション ID とイベントの説明を平文に整形する。
3. インストール先のパスから `service` を `Claude Code` または `Codex` とし、整形した `text` と、`cwd` 末尾のディレクトリ名を `repo` として JSON で送る。ディレクトリ名が空、`unknown`、空白のみ、または200文字を超える場合は、notify-server が 400 を返さないよう `repo` キー自体を送らない。`repo` は Slack 本文には含まれず、サーバー側の `logs/relay.jsonl` に記録される。
4. `127.0.0.1` の `/notify` に Bearer トークン付きで POST する。ポートは `NOTIFY_PORT` で指定でき、既定値は `8787`。

根拠: `components/hooks/notify-slack.sh`

## 統合ポイント

- 呼び出し元は Claude Code と Codex の `Notification`、`Stop` フック。インストーラーが既存のパスに登録する。
- notify-server とフックが同じトークンファイルを参照する。Slack Webhook URL は notify-server 側で設定する。

## 注意事項・既知の制限

- トークンはファイルディスクリプターで curl に渡す。curl のユーザー設定とプロキシを無効にし、送信先をループバックに固定する。
- フックは通知送信を最大10秒待つ。中継サーバーに到達できない場合やサーバーがエラーを返した場合も、フックは正常終了する。

## 変更履歴（git log より自動生成）

- 826c4da fix(#479): validate the shared token file format
- 5700cb6 feat(#479): relay notification hooks through notify-server
- 6085a27 refactor(#422): separate project and global installation (#423)
