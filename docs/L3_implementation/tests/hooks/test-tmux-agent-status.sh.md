# `tests/hooks/test-tmux-agent-status.sh`

## 目的・検証範囲

tmux を偽コマンドに差し替え、`components/hooks/tmux-agent-status.sh` が window 名へ付けるアイコンを検証する。実際の tmux は使わない。偽 tmux は `display-message` で指定の window 名を返し、`rename-window` の最後の引数を記録する。

- 明示アイコン: 従来どおり先頭に付く。既知の状態 prefix（`✅`・`🔵`・`🔴`・`🔔`・`💬`・`⏳`）は置換され、積み重なった prefix もすべて除去される。
- `auto` の Notification: `elicitation_dialog`・`elicitation_url_dialog`・`agent_needs_input` は 💬、それ以外（`permission_prompt`・`agent_completed`・`auth_success`）は 🔔。
- `auto` の Stop: 最後の非空行の `[workflow-status:approval|answer|subagent|complete]` が 🔔・💬・⏳・✅ になる。状態行なし・メッセージなしは ✅。CRLF の状態行も解釈する。要約なしの状態行は無視する。実行中の subagent は complete と状態行なしを ⏳ にするが、approval は上書きしない。完了済みの subagent は影響しない。
- 共通 helper `components/hooks/lib/workflow-status.sh` が、絶対パス・相対パスのどちらの install symlink 経由で呼ばれても見つかること。
- 対応するアイコンがないイベント、不正な JSON、空の stdin、tmux 外では window 名を変更しない。
- 診断ログ（一時的・issue #543）: スクリプトを一時ディレクトリへコピーして検証する（リポジトリ本体の `diagnostics/` には書かない）。偽 tmux は `window_index` を含む `display-message` に `FAKE_TARGET` を返す。環境変数なしではログを書かない。有効時は必要な項目を1行で記録し、`TMUX_PANE` が空なら `tmux_pane=<unset>`・`target_pane=none` になる。約100KB 超で古い行を切り詰め最新行を残す。診断ディレクトリがない場合は作らず、ログが書けなくてもアイコン更新は止めない。原因判明後は診断ログとともにこのテストを削除する。

実行方法は [テストガイド](../../../L2_development/test.md) を参照。

根拠: `tests/hooks/test-tmux-agent-status.sh`

## 変更履歴（git log より自動生成）

- 1a52b0e feat(#543): add opt-in diagnostic log to tmux-agent-status hook
- a8c8049 fix(#539): delete session approval state only when the workflow reports complete (#540)
- 4129dc8 fix(#537): skip idle_prompt in Notification hooks and align tmux icons with Slack (#538)
