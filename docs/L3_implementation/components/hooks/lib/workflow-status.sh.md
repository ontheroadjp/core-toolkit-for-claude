# components/hooks/lib/workflow-status.sh

## 目的・役割

`components/hooks/lib/workflow-status.sh` は `components/hooks/cleanup-session.sh` と `components/hooks/tmux-agent-status.sh` が共有する、Stop hook の workflow 状態判定ライブラリである。`source` して使い、シェルオプションは設定しない（呼び出し元が管理する）。

根拠: `components/hooks/lib/workflow-status.sh:1-9`

## 動作の概要

`workflow_stop_state [payload]` は Stop の payload JSON を受け取り、次のいずれか1つを標準出力へ出す。

| 出力 | 条件 |
|---|---|
| `approval` / `answer` / `subagent` / `complete` | `last_assistant_message` の最後の非空行（CR は除去）が `[workflow-status:<state>] <要約>` で、要約が空でない |
| `none` | 上記以外（状態行なし、形式不正、メッセージなし・文字列でない、不正な JSON、空の payload、`jq` がない） |

`background_tasks` に実行中（`running`）または待機中（`pending`）の `subagent` があるときは、`complete` と `none` を `subagent` に置き換える。`approval` と `answer` は上書きしない。完了済みの subagent や subagent 以外のタスクは影響しない。

根拠: `components/hooks/lib/workflow-status.sh:11-36`, `tests/hooks/test-workflow-status.sh`

## 重要な設計判断

- 呼び出し元ごとの扱いは次のとおり。`cleanup-session.sh` は `complete` のときだけ session state を削除する。`tmux-agent-status.sh` は Stop のアイコンを `approval` → 🔔、`answer` → 💬、`subagent` → ⏳、`complete`・`none` → ✅ に対応づける。
- 判定に失敗する経路はすべて `none`（削除しない・✅）に倒す。`jq` がない場合も hook を失敗させない。
- 状態行は最後の非空行だけを見る。`notify-slack.sh` はコードフェンスや `<pre>` 内の行を除外し、要約を整形して Slack に送るため独自のパーサを持つ。状態名の語彙（`approval|answer|subagent|complete`）を変えるときは、この helper と `notify-slack.sh` の両方を更新する。

## 統合ポイント

- 呼び出し元: `components/hooks/cleanup-session.sh`、`components/hooks/tmux-agent-status.sh`（`auto` モードの Stop）。
- `install.sh` は `components/hooks/lib/*.sh` を glob で各 agent の `hooks/lib` へ symlink するため、登録の変更は不要。呼び出し元は自身の symlink を解決した先の `lib/` からこのファイルを読む。
- 依存: `jq`。

## 注意事項・既知の制限

- 状態行は AI が書く文字列であり、偽装され得る。この helper の結果で起きる変化は、session state の削除と tmux のアイコンだけである。
- 状態行を書き忘れた応答は `none` になる。

## 変更履歴（git log より自動生成）

- 63c5b32 fix(#539): delete session approval state only when the workflow reports complete
