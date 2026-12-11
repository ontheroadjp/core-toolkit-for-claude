# 設定

## hooks の登録

以下を `~/.claude/settings.json` に追加して Claude Code hooks を有効化します。`jq` が利用可能な場合、`install.sh` が自動で設定します。

```json
{
  "hooks": {
    "PreToolUse": [
      {
        "matcher": "",
        "hooks": [{
          "type": "command",
          "command": "bash ~/.claude/hooks/auto-approve-readonly.sh"
        }]
      },
      {
        "matcher": "Bash",
        "hooks": [{
          "type": "command",
          "command": "bash ~/.claude/hooks/guard-destructive-cmd.sh"
        }]
      },
      {
        "matcher": "",
        "hooks": [{
          "type": "command",
          "command": "bash ~/.claude/hooks/tmux-agent-status.sh 🔵"
        }]
      }
    ],
    "UserPromptSubmit": [
      {
        "matcher": "",
        "hooks": [{
          "type": "command",
          "command": "bash ~/.claude/hooks/tmux-agent-status.sh 🔵"
        }]
      }
    ],
    "PostToolUse": [
      {
        "matcher": "",
        "hooks": [{
          "type": "command",
          "command": "bash ~/.claude/hooks/tmux-agent-status.sh 🔵"
        }]
      }
    ],
    "Notification": [
      {
        "matcher": "",
        "hooks": [{
          "type": "command",
          "command": "bash ~/.claude/hooks/tmux-agent-status.sh 🔴"
        }]
      }
    ],
    "Stop": [
      {
        "matcher": "",
        "hooks": [
          { "type": "command", "command": "bash ~/.claude/hooks/cleanup-session.sh" },
          { "type": "command", "command": "bash ~/.claude/hooks/tmux-agent-status.sh ✅" }
        ]
      }
    ]
  }
}
```

Codex CLI では、同じイベント構造を `~/.codex/hooks.json` に登録し、コマンドパスは `~/.codex/hooks/*.sh` を使います。インストール後は `/hooks` で hooks を確認し、trust してください。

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
claude() { bash ~/.claude/hooks/tmux-agent-status.sh ✅; command claude "$@"; }
codex()  { bash ~/.claude/hooks/tmux-agent-status.sh ✅; command codex  "$@"; }
```

## ステータスライン

`./setup_statusline.sh` を実行すると、Claude Code のステータスバーに以下が表示されます:

```
CTX:35% | 5h:12%(>23:00) | 7d:41%(>06/15 23:00)
```

- **CTX** — コンテキストウィンドウ使用率
- **5h** — 5時間レート制限の使用率とリセット時刻
- **7d** — 7日間レート制限のリセット日時

レート制限データは Claude.ai Pro/Max サブスクライバーのみ利用可能です。
