# 設定

## Hook

`jq` が利用可能な場合、[プロジェクト用インストーラー](./installation) が Claude Code の hook を `.claude/settings.local.json`、Codex CLI の hook を `.codex/hooks.json` に登録します。Codex CLI ではインストール後に `/hooks` で内容を確認して信頼します。

承認 hook は Claude Code では `PreToolUse`、Codex CLI では `PermissionRequest` に登録されます。コマンドのガードは両方で `PreToolUse`、セッションの片付けは `Stop` です。

## Hook リファレンス

### auto-approve-readonly.sh

安全な読み取り専用ツール呼び出しの許可プロンプトを排除します。

- `Read` ツールを常に自動承認
- 読み取り専用 `Bash` コマンドを自動承認: `git status/log/diff`、`ls`、`cat`、`grep`、`fd`、`curl`（ファイルダウンロードなし）、`npm`（install なし）、`pytest` など
- 現在セッションの `session-approved` ファイルに列挙されたスコープ内の書き込みを自動承認
- 複合コマンド（`&&`、`||`、`;`、`|`）は分割評価 — 全セグメントが安全な場合のみ承認
- 書き込みリダイレクト（`>`）は通常の許可フローへ

### guard-destructive-cmd.sh

危険なコマンドを Claude が実行する前にブロックまたは委譲します。

- **Level 0（即時ブロック）:** システムディレクトリへの `rm -rf`、`dd`/`mkfs`、fork bomb、`git filter-branch`
- **Level 1（ユーザーへ委譲）:** `git push --force`、`git reset --hard`、`git clean -fd`、`git branch -D`

### トークン使用量（廃止された `log-token-usage.sh`）

セッション単位のトークン使用量ログ hook と `/analyze-token-usage` は廃止されました。トークン傾向は週次集計で確認します。`python3 scripts/aggregate_native_logs.py` が ISO 週ごとのトークン数・キャッシュ率・セッション数・ターン数を `logs/native-weekly/summary.jsonl` に追記します。以前のインストールで `log-token-usage.sh` を `.claude/settings.local.json`（または `.codex/hooks.json`）に登録している場合、その Stop エントリを手動で削除してください。`install.sh` を再実行しても削除されません。

### アクセスログ（廃止された `log-access-*.sh`）

アクセスログ hook（`log-access-prompt.sh`、`log-access-tool.sh`、`log-access-stop.sh`）と `/analyze-access` は廃止されました。以前のインストールでこれらを `.claude/settings.local.json`（または `.codex/hooks.json`）に登録している場合、UserPromptSubmit・PostToolUse・Stop のエントリを手動で削除してください。`install.sh` を再実行しても削除されません。

### `logs/` 配下の既存ファイル

`logs/` は gitignore 済みの machine-local ディレクトリです。ログ system の退役後も既存ファイルはそのまま保持されます。`logs/access/`、`logs/token-usage/`、`logs/work-runs/`、`logs/reports/` は書き込み元がなくなった履歴データで、`logs/auto-approve/` の過去月は旧形式を含む場合があります。どのツールも削除・移動しません。不要なら手動で削除してください。現行の出力は `logs/auto-approve/YYYY-MM.log`（blocked 判定のみ）と `logs/native-weekly/summary.jsonl` です。

### cleanup-session.sh

セッション終了時に `${XDG_STATE_HOME:-$HOME/.local/state}/claude-code-kit/sessions/<session-id>/` 配下（repository 別の `<repo-key>/session-approved` を含む）の現在セッションの承認 state を削除し、承認が次のセッションへ持ち越されたり、同時セッション間で混線したりしないようにします。

### notify-slack.sh

設定済みの場合に、ワークフローの状態を Slack に通知します。

### tmux-agent-status.sh

tmux ウィンドウタイトルの左端に AI agent のリアルタイム稼働状態を絵文字プレフィックスで表示します。tmux 外では無音で終了します。

| イベント | 絵文字 | 意味 |
|---|---|---|
| `UserPromptSubmit` | 🔵 | 新しい指示の実行開始 |
| `PreToolUse` | 🔵 | ツール実行の開始・再開 |
| `PostToolUse` | 🔵 | ツール実行後も AI が処理中 |
| `Notification` | 🔴 | 承認・入力待ち |
| `Stop` | ✅ | アイドル |

起動直後（フックが発火する前）にも ✅ を表示したい場合は、`~/.zshrc` にシェルラッパー関数を追加します:

```bash
claude() { bash .claude/hooks/tmux-agent-status.sh ✅; command claude "$@"; }
codex()  { bash .codex/hooks/tmux-agent-status.sh ✅; command codex  "$@"; }
```

## ステータスライン

[グローバルインストーラー](./installation) で Claude Code または Codex CLI を選ぶと、選んだエージェントのステータスラインを設定できます。
