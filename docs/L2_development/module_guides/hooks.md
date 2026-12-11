# hooks/

Claude Code および Codex CLI の hook scripts を置くディレクトリ。

## 仕組み

`install.sh` が選択した agent の対象リポジトリにある `.claude/hooks/` または `.codex/hooks/` に各 `.sh` ファイルを symlink し、
同じ対象リポジトリの `.claude/settings.local.json`（Claude 用）または `.codex/hooks.json`（Codex 用）に hook エントリを登録する。

Claude Code は hook イベント発生時に登録された script を実行し、script の JSON 出力によって
ツール呼び出しの承認・ブロック・ユーザー確認フォールバックを制御する。

## イベントとセマンティクス

| イベント | 対応 hook | 役割 |
|---|---|---|
| `PreToolUse` | `auto-approve-readonly.sh`, `guard-destructive-cmd.sh` | ツール呼び出し前の承認・ブロック判定 |
| `PostToolUse` | `tmux-agent-status.sh` | ツール実行後のステータス更新 |
| `UserPromptSubmit` | `tmux-agent-status.sh` | ユーザー入力受信時のステータス更新 |
| `Notification` | `notify-slack.sh`, `tmux-agent-status.sh` | 権限要求・通知発生時の Slack 通知とステータス更新 |
| `Stop` | `cleanup-session.sh`, `notify-slack.sh`, `tmux-agent-status.sh` | 応答完了時のクリーンアップ、Slack 通知、ステータス更新 |

## ファイル一覧

| ファイル | 用途 |
|---|---|
| `auto-approve-readonly.sh` | PreToolUse hook。Read・読み取り専用 Bash・session-approved カテゴリ（検証マーカーが有効な場合のみ参照）を自動承認。作業 repo 内の Write/Edit/apply_patch は条件付き WIP commit 後に承認 |
| `guard-destructive-cmd.sh` | PreToolUse hook。`lib/approval-safety.sh` を使って破壊的 Bash コマンドをブロックする wrapper |
| `cleanup-session.sh` | Stop hook。`sessions/<sid>/`（repository 別 `<repo-key>/session-approved` を含む）を再帰削除する。session tmp は削除しない |
| `notify-slack.sh` | Claude Code と Codex の承認待ち・応答終了・ワークフローの状態をローカルの notify-server 経由で Slack に通知 |
| `tmux-agent-status.sh` | tmux ウィンドウタイトルに AI エージェントの状態を表示 |
| `lib/` | hook 間で共有する helper 関数ライブラリ |

## Slack 通知の設定

同じマシンで notify-server を起動し、サーバーセットアップで用意した共有トークンを `${XDG_CONFIG_HOME:-$HOME/.config}/notify-server/token` に置く。各プロジェクトのフックはこのファイルを直接読む。既定の送信先は `http://127.0.0.1:8787/notify`。送信 JSON には対象リポジトリとして `cwd` のディレクトリ名を `repo` で含める（空・`unknown`・200文字超の場合は省略）。サーバーの公開ポートを変えた場合は、CLI を起動する環境でも `NOTIFY_PORT` に同じポートを設定する。

通知元のペインを Slack から開くには、`pane_url` に対応する notify-server を使用し、tmux 内で Claude Code または Codex を起動する環境に `TMUX_DASHBOARD_BASE_URL` をエクスポートする。この環境の `PATH` に Node.js が必要になる。Slack を開く端末からアクセスでき、通知元と同じ tmux サーバーを表示するダッシュボードのベース URL を指定する。リンク先ではダッシュボードの認証が適用される。ベース URL やペイン ID が取得できない場合、または Node.js が利用できない場合はリンクを省略する。

既存のフック登録とシンボリックリンクは引き続き使用できる。Slack Webhook URL は notify-server 側で設定する。旧フック用の `CLAUDE_CODE_KIT_WAIT_NOTIFY_SLACK_WEBHOOK_URL` は削除できる。

Slack には、検知できた承認待ち・回答待ち・子エージェント待ち・作業完了を見出しで表示する。通常の `Stop` では「Response ended」と、取得できた応答の短い抜粋が表示される。`/work` と `/review-merge` の親は確認済みの状態を応答の末尾に明示する。通知の仕様は [notify-slack.sh](../../L3_implementation/components/hooks/notify-slack.sh.md) を参照。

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
# Codex CLI:
bash .codex/hooks/tmux-agent-status.sh ✅
```
