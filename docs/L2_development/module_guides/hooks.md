# hooks/

Claude Code および Codex CLI の hook scripts を置くディレクトリ。

## 仕組み

`install.sh` が対象リポジトリの `.claude/hooks/` と `.codex/hooks/` の両方に各 `.sh` ファイルを symlink し、
同じ対象リポジトリの `.claude/settings.local.json`（Claude 用）または `.codex/hooks.json`（Codex 用）に hook エントリを登録する。

Claude Code は hook イベント発生時に登録された script を実行し、script の JSON 出力によって
ツール呼び出しの承認・ブロック・ユーザー確認フォールバックを制御する。

## イベントとセマンティクス

| イベント | 対応 hook | 役割 |
|---|---|---|
| `PreToolUse` | `auto-approve-readonly.sh`, `guard-destructive-cmd.sh` | ツール呼び出し前の承認・ブロック判定 |
| `PostToolUse` | `tmux-agent-status.sh` | ツール実行後のステータス更新 |
| `UserPromptSubmit` | `tmux-agent-status.sh` | ユーザー入力受信時のステータス更新 |
| `Notification` | `notify-slack.sh`, `tmux-agent-status.sh` | 権限要求・通知発生時の Slack 通知とステータス更新（`idle_prompt` を除く。Claude Code のみ） |
| `Stop` | `cleanup-session.sh`, `notify-slack.sh`, `tmux-agent-status.sh` | 応答完了時の Slack 通知とステータス更新。`cleanup-session.sh` は `[workflow-status:complete]` で終わるターンだけ session state を削除する |

## ファイル一覧

| ファイル | 用途 |
|---|---|
| `auto-approve-readonly.sh` | PreToolUse hook。Read・読み取り専用 Bash・session-approved カテゴリ（検証マーカーが有効な場合のみ参照）を自動承認。作業 repo 内の Write/Edit/apply_patch は条件付き WIP commit 後に承認 |
| `guard-destructive-cmd.sh` | PreToolUse hook。`lib/approval-safety.sh` を使って破壊的 Bash コマンドをブロックする wrapper |
| `cleanup-session.sh` | Stop hook。応答が `[workflow-status:complete]` で終わり、実行中の subagent がいないときだけ、`sessions/<sid>/`（repository 別 `<repo-key>/session-approved`・検証マーカー・配送先スナップショットを含む）を再帰削除する。それ以外の Stop では何も削除しない。session tmp は削除しない |
| `notify-slack.sh` | Claude Code と Codex の承認待ち・応答終了・ワークフローの状態をローカルの notify-server 経由で Slack に通知 |
| `tmux-agent-status.sh` | tmux ウィンドウタイトルに AI エージェントの状態を表示。`auto` では Slack 通知と同じアイコン（🔔・💬・⏳・✅）を hook の JSON から選ぶ |
| `lib/` | hook 間で共有する helper 関数ライブラリ |

## Slack 通知の設定

同じマシンで notify-server を起動し、サーバーセットアップで用意した共有トークンを `${XDG_CONFIG_HOME:-$HOME/.config}/notify-server/token` に置く。各プロジェクトのフックはこのファイルを直接読む。既定の送信先は `http://127.0.0.1:8787/notify`。通知本文と送信 JSON の `repo` には Git 作業ツリーの最上位名を使う。linked worktree で共有 Git ディレクトリが `.git` の場合は、本体の名前で同じ通知スレッドに送る。Git 管理外や作業ツリーの取得に失敗した場合は `cwd` の末尾のディレクトリ名を使う。名前が空、`unknown`、空白のみ、または200文字超の場合は `repo` を省略する。サーバーの公開ポートを変えた場合は、CLI を起動する環境でも `NOTIFY_PORT` に同じポートを設定する。

Slack 通知の末尾にペイン詳細 URL を付けるには、tmux 内で Claude Code または Codex を起動する環境に `TMUX_DASHBOARD_BASE_URL` をエクスポートする。Slack を開く端末からアクセスでき、通知元と同じ tmux サーバーを表示するダッシュボードのベース URL を指定する。認証情報、クエリ、フラグメントを含まない URL を使う。リンク先ではダッシュボードの認証が適用される。ベース URL やペイン ID が取得できない場合は URL の行を省略する。

既存のフック登録とシンボリックリンクは引き続き使用できる。Slack Webhook URL は notify-server 側で設定する。旧フック用の `CLAUDE_CODE_KIT_WAIT_NOTIFY_SLACK_WEBHOOK_URL` は削除できる。

Slack には、検知できた承認待ち・回答待ち・子エージェント待ち・作業完了を見出しで表示する。通常の `Stop` では「Response ended」と、取得できた応答の短い抜粋が表示される。`/work` と `/review-merge` の親は確認済みの状態を応答の末尾に明示する。通知の仕様は [notify-slack.sh](../../L3_implementation/components/hooks/notify-slack.sh.md) を参照。

Claude Code では、Stop の約60秒後に発火する `idle_prompt` の Notification を `install.sh` の登録（matcher `^(?!idle_prompt$).*`）で除外している。これにより Slack の2通目の通知と、tmux ウィンドウ名の ✅ から 🔴 への上書きが起きない。`tmux-agent-status.sh` は `auto` で呼ばれると、Notification と Stop の JSON から Slack 通知と同じアイコン（承認待ち 🔔、回答待ち 💬、子エージェント待ち ⏳、完了 ✅）を選ぶ。作業中の 🔵 と、状態行のない応答終了の ✅ は従来どおりで、Codex の登録は明示アイコン（🔴・✅）のまま。

**一時的な診断ログ（issue #543）:** 別 window のアイコンが書き換わる症状の原因を特定するため、`tmux-agent-status.sh` は環境変数 `TMUX_AGENT_STATUS_DEBUG=1` のときだけ `diagnostics/tmux-agent-status/debug.log` に1行追記する（`TMUX_PANE`・対象 window・親プロセスなど）。ディレクトリがなければ何も書かず、失敗してもアイコン更新は止めない。原因判明後に削除する前提で、調査の経緯と読み方は `diagnostics/tmux-agent-status/README.md` にある。このディレクトリは README を含めて `.gitignore` で除外された machine-local な領域で、使う側が `mkdir -p` で作る。

## 承認フローの概要（auto-approve-readonly.sh）

```
PreToolUse イベント
  │
  ├─ session-approved fast path（検証マーカー有効時のみ）→ 承認
  ├─ Read ツール → 承認
  ├─ 読み取り専用 Bash → 承認
  ├─ 作業 repo 内 Write/Edit/apply_patch → 条件付き WIP commit → 承認
  ├─ 破壊的操作 → ブロック
  └─ 分類不能 → ユーザー確認フォールバック
```

`main`、detached HEAD、branch 名取得失敗時は WIP commit を作成せず、承認判定は変わらない。

## 使い方

```bash
# インストール（symlink 作成と settings 登録）
./install.sh

# hook を手動テストする場合
bash tests/hooks/test-approval-hooks.sh
```

tmux ステータス表示を手動で呼ぶ場合は、対象リポジトリ root で次を実行する:

```bash
bash .claude/hooks/tmux-agent-status.sh ✅
# hook の JSON から Slack 通知と同じアイコンを選ぶ（標準入力に JSON を渡す）:
echo '{"hook_event_name":"Notification","notification_type":"permission_prompt"}' | bash .claude/hooks/tmux-agent-status.sh auto
# Codex CLI:
bash .codex/hooks/tmux-agent-status.sh ✅
```
