# components/hooks/tmux-agent-status.sh

## 目的・役割

`components/hooks/tmux-agent-status.sh` は Claude Code / Codex hook から呼び出され、現在の tmux window 名の先頭に AI agent の状態アイコンを付ける補助スクリプトである。

引数に表示したいアイコンを 1 つ受け取る。引数なしで呼び出すと「クリアモード」としてプレフィックスを除去し、アイコンなしの素の window 名に戻す。引数 `auto` では hook の stdin JSON からアイコンを自分で決める（Slack 通知のアイコンに揃える）。tmux 外では何も出力せず終了する。

根拠: `components/hooks/tmux-agent-status.sh:1-22`

## 動作概要

1. 第 1 引数からアイコンを取得する（省略可）。
2. `$TMUX` が未設定の場合は tmux 外とみなし終了する。
3. 第 1 引数が `auto` の場合は、共通 helper を読み込み、stdin の hook JSON からアイコンを決める（後述）。決められなければ window 名を変えず終了する。
4. `$TMUX_PANE` がある場合は tmux command の対象として指定する。
5. 現在の window 名を取得する。
6. 既知の状態 prefix（`✅ `, `🔵 `, `🔴 `, `🔔 `, `💬 `, `⏳ `）が先頭に積まれている限り除去する。`🔴` は旧登録が残した prefix を戻すために残している。
7. アイコンが指定されている場合は `${EMOJI} ${CLEAN}` で rename-window する。引数なしの場合は `${CLEAN}` のみで rename-window する（クリアモード）。

根拠: `components/hooks/tmux-agent-status.sh:17-80`

## 主要な判定ロジック

### tmux 外の no-op

`$TMUX` が空の場合は `exit 0` する。hook は tmux 外でも実行され得るため、通常の AI session を邪魔しない。

根拠: `components/hooks/tmux-agent-status.sh:18`

### `auto` モード（Slack 通知のアイコンに揃える）

`jq` で stdin の JSON を読み、`hook_event_name` ごとにアイコンを決める。`jq` がない、JSON が不正、対応するアイコンがないイベントでは window 名を変えない。

| 契機 | アイコン |
|---|---|
| Notification: `elicitation_dialog` / `elicitation_url_dialog` / `agent_needs_input` | 💬 |
| Notification: 上記以外のタイプ | 🔔 |
| Stop: 最後の非空行が `[workflow-status:approval] <要約>` | 🔔 |
| Stop: `[workflow-status:answer] <要約>` | 💬 |
| Stop: `[workflow-status:subagent] <要約>` | ⏳ |
| Stop: `[workflow-status:complete] <要約>` | ✅ |
| Stop: 状態行なし（応答終了） | ✅ |
| Stop: `background_tasks` に実行中・待機中の subagent があり、状態が complete または状態行なし | ⏳ |

作業中の 🔵 は Slack に対応する通知がないため、`PreToolUse` などは従来どおり明示引数で登録する。応答終了の ✅ も従来の tmux アイコンを維持する。

重要な設計判断: Stop の状態判定（最後の非空行の状態行と、実行中・待機中の subagent による上書き）は共通 helper `components/hooks/lib/workflow-status.sh` の `workflow_stop_state` に任せ、`cleanup-session.sh` と共有する。helper は symlink 経由の呼び出しでも見つかるよう、このスクリプト自身の symlink を解決して `lib/` を探す（絶対・相対どちらの symlink も可）。helper が見つからない、または `jq` がない場合は window 名を変えない。Notification のタイプ判定はこのスクリプトに持つ。`notify-slack.sh` は要約の整形も行うため独自のパーサを持ち、状態名の語彙を変える場合は helper と `notify-slack.sh` の両方を更新する。

根拠: `components/hooks/tmux-agent-status.sh:8-52`, `components/hooks/lib/workflow-status.sh`, `tests/hooks/test-tmux-agent-status.sh`

### 対象 pane の固定

`$TMUX_PANE` が存在する場合は `tmux display-message` と `tmux rename-window` に `-t "$TMUX_PANE"` を渡す。複数 client/session がある場合でも、hook を起動した pane が属する window を対象にするためである。

根拠: `components/hooks/tmux-agent-status.sh:78-81`

### prefix の正規化

既知の状態 prefix を while loop で繰り返し除去する。これにより `🔴 ✅ zsh` のように過去の状態が複数積まれた window 名でも、次回更新時に単一 prefix へ戻る。

根拠: `components/hooks/tmux-agent-status.sh:85-97`

### クリアモード（引数なし）

`$EMOJI` が空の場合は prefix を除去した `$CLEAN` だけで `rename-window` する。プロセス終了時に window 名からアイコンを消すために使う。以前は引数なしを「何もしない」として exit していたが、プロセス終了後のクリアが必要になったため変更した。

根拠: `components/hooks/tmux-agent-status.sh:101-105`

### 診断ログ（一時的・issue #543）

> **原因の調査が終わったら削除する一時機能である。** 調査の経緯・仮説・読み方は `diagnostics/tmux-agent-status/README.md` に置く。このディレクトリは git 管理外（`.gitignore`）で、使うマシンのローカルにだけ存在する。

「別 window のエージェントが window 0 のアイコンを書き換える」症状の原因を、実環境の発生例から特定するための opt-in ログ。環境変数 `TMUX_AGENT_STATUS_DEBUG=1` のときだけ、`rename-window` の直前に `debug_log` が `<toolkit repo>/diagnostics/tmux-agent-status/debug.log` へ1行追記する。

- 記録項目: 時刻、`TMUX_PANE`（空なら `<unset>`）、`-t` に指定したペイン（指定なしは `none`）、実際に書き換わる window（`index:name (window_id)`）、親プロセスの PID とコマンド名、作業ディレクトリ、渡された引数、付けるアイコン。
- 保存先はスクリプトの実体（`readlink -f`）から `../../diagnostics/tmux-agent-status` を辿って決める。symlink 経由でも toolkit 本体に書く。ディレクトリが存在しなければ作らず、何も書かない（git 管理外なので、使う側が `mkdir -p diagnostics/tmux-agent-status` で作る）。
- 約100KB を超えたら古い行を切り詰め（直近300行を残す）、最新行は保持する。
- ベストエフォートで、失敗（書き込み不可、ディレクトリなし、`ps`・`tmux` の失敗）はアイコン更新を止めない。環境変数がなければ何もせず、挙動は変わらない。
- ディレクトリ全体（`README.md` と `debug.log`）が `.gitignore` の `diagnostics/tmux-agent-status/` で除外される。

重要な設計判断: ログ保存先を `logs/` ではなく専用ディレクトリにしたのは、後続のエージェントが README（症状・テスト履歴・仮説）をログと同じ場所で読めるようにするため（ユーザー指定）。README も含めてディレクトリ全体を git 管理外にしたのはユーザーの決定で、契約テスト（`tests/commands/test-workflow-contracts.sh` の「ルート以外の README.md を置かない」検査）が `--exclude-standard` で除外済みファイルを対象にしないことを利用している。調査メモはこのマシンのログと一体の情報なので、他のクローンへ配る必要がない。ログの有効化をコード変更ではなく環境変数にしたのは、通常運用の挙動と速度を変えずに、再発した時点で採取できるようにするため。

根拠: `components/hooks/tmux-agent-status.sh:15-37`, `components/hooks/tmux-agent-status.sh:99`, `.gitignore`, `diagnostics/tmux-agent-status/README.md`

## 統合ポイント

`install.sh` が Claude Code と Codex の hook 設定にこのスクリプトを登録する。主な意味づけは以下である。

- `UserPromptSubmit` / `PreToolUse` / `PostToolUse`: `🔵`（処理中）
- Claude Code の `Notification` と `Stop`: `auto`（Slack 通知のアイコンに揃える）。`Notification` は matcher で `idle_prompt` を除外する
- Codex の `Notification`: `🔴`（許可待ち）、`Stop`: `✅`（ターン完了）。`auto` は使わず従来の明示アイコンのまま
- プロセス終了: 引数なし呼び出し（クリア）

シェルラッパーでプロセス終了時に引数なしで呼び出す:
```bash
claude() { command claude "$@"; bash ~/.claude/hooks/tmux-agent-status.sh 2>/dev/null; }
codex()  { command codex  "$@"; bash ~/.claude/hooks/tmux-agent-status.sh 2>/dev/null; }
```

根拠: `install.sh:103-140`

## 注意事項・既知の制限

`tmux rename-window` を使うため、window 名は hook 実行時点で更新される。tmux の window 名を常時自動追従させる仕組みではない。

`tmux rename-window` の失敗は hook 全体の失敗として表に出さず、無音で終了する。status 表示は補助機能であり、AI tool 実行を止めるべきではないためである。

claude/codex を Ctrl+C で中断した場合、シェルラッパーの後続コマンドが走らないことがある。その場合はアイコンが残る（許容範囲）。

根拠: `components/hooks/tmux-agent-status.sh:101-105`

## 変更履歴（git log より自動生成）

- 1a52b0e feat(#543): add opt-in diagnostic log to tmux-agent-status hook
- a8c8049 fix(#539): delete session approval state only when the workflow reports complete (#540)
- 4129dc8 fix(#537): skip idle_prompt in Notification hooks and align tmux icons with Slack (#538)
- 6085a27 refactor(#422): separate project and global installation (#423)
