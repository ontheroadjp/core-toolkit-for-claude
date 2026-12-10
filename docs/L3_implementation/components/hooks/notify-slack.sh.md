# components/hooks/notify-slack.sh specification

## 目的・役割

Claude Code と Codex の通知をローカルの notify-server に送る。Slack への転送は notify-server が行う。

根拠: `components/hooks/notify-slack.sh:1-2`, `docs/L2_development/module_guides/hooks.md`

## 動作の概要

1. `${XDG_CONFIG_HOME:-$HOME/.config}/notify-server/token` から共有トークンを読み取る。ファイルがなければ通知をスキップする。
2. stdin の JSON から `hook_event_name`、`cwd`、`session_id`、`message` を取り出し、リポジトリ名、Git ブランチ、短縮セッション ID とイベントの説明を平文に整形する。
3. インストール先のパスから `service` を `Claude Code` または `Codex` とし、整形した `text` と一緒に JSON で送る。
4. `127.0.0.1` の `/notify` に Bearer トークン付きで POST する。ポートは `NOTIFY_PORT` で指定でき、既定値は `8787`。

根拠: `components/hooks/notify-slack.sh`

## 統合ポイント

- 呼び出し元は Claude Code と Codex の `Notification`、`Stop` フック。インストーラーが既存のパスに登録する。
- notify-server とフックが同じトークンファイルを参照する。Slack Webhook URL は notify-server 側で設定する。

## 注意事項・既知の制限

- トークンはファイルディスクリプターで curl に渡す。curl のユーザー設定とプロキシを無効にし、送信先をループバックに固定する。
- フックは通知送信を最大10秒待つ。中継サーバーに到達できない場合やサーバーがエラーを返した場合も、フックは正常終了する。

## 変更履歴（git log より自動生成）

- d4bd418 feat(#267): add /coding-sh command and enforce shellcheck across all shell scripts
- fa587bc chore: restore notify-slack.sh and register in install.sh
- 5b3ee20 chore: remove notify-slack.sh hook
- 3425c31 fix(hooks): rename env var to CLAUDE_CODE_KIT_WAIT_NOTIFY_SLACK_WEBHOOK_URL
- a879c9f feat(#65): add notify-slack hook for input-wait states
