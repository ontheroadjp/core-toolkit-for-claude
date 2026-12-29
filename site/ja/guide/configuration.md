# 設定

## Hook

`jq` が利用可能な場合、[プロジェクト用インストーラー](./installation) が Claude Code の hook を `.claude/settings.local.json`、Codex CLI の hook を `.codex/hooks.json` に登録します。Codex CLI ではインストール後に `/hooks` で内容を確認して信頼します。

承認 hook は Claude Code では `PreToolUse`、Codex CLI では `PermissionRequest` に登録されます。コマンドのガードは両方で `PreToolUse`、セッションの片付けは `Stop` です。

## Hook リファレンス

### auto-approve-readonly.sh

読み取り専用、または元に戻しやすいツール呼び出しの許可プロンプトを省きます。

- `Read` ツールを常に自動承認
- 読み取り専用 `Bash` コマンドを自動承認: `git status/log/diff`、`ls`、`cat`、`grep`、`fd`、`curl`（ファイルダウンロードなし）など
- `npm` は、`npm view` や `npm ls` など情報を表示するコマンドだけを自動承認
- 作業中のリポジトリ内のファイル編集を自動承認。ただし保護対象のパスは除く: `.git`、`.claude/settings.json`、`.claude/settings.local.json`、`.codex/hooks.json`、`.codex/config.toml`、`.mcp.json`
- 作業中のリポジトリ内のパスを1つだけ指定した `rm` と `rm -rf` を自動承認。未コミットの変更や未追跡のファイルは、消すと元に戻せない
- 作業ブランチでの `git commit -m "<メッセージ>"` を自動承認し、`main` での `git commit` はすべてブロック
- 現在の `session-approved` ファイルに列挙された操作を自動承認。ただし、ワークフローがファイルを検証した後、内容が変わっていない間だけ有効
- 複合コマンド（`&&`、`||`、`;`、`|`）は分割評価 — 全セグメントが安全な場合のみ承認
- `pytest`、`npm install`、書き込みリダイレクト（`>`）など、安全と判定できないコマンドは通常の許可フローへ

### guard-destructive-cmd.sh

破壊的なコマンドを、エージェントが実行する前にブロックします。検出したコマンドはすべてブロックします。本当に必要な場合は、自分の端末で実行してください。

- **システム:** システムディレクトリへの `rm -rf`、デバイスへの `dd`、`mkfs`、`wipefs`、fork bomb
- **Git の履歴とブランチ:** `git push --force`、`git filter-branch`、`git filter-repo`、`git branch -D`、`main` での `git commit`
- **未コミットの作業:** `git reset --hard`、`git clean -fd`、`git checkout .`、`git restore .`、`git stash drop`、`git stash clear`

### cleanup-session.sh

現在のセッションの承認 state を、`${XDG_STATE_HOME:-$HOME/.local/state}/claude-code-kit/sessions/<session-id>/<repo-key>/session-approved` を含め、全リポジトリ分削除します。削除するのは、ターンが `[workflow-status:complete]` で終わり、実行中のサブエージェントがない場合だけです。それ以外の停止では、ワークフローを続けられるように state を残します。

### notify-slack.sh {#notify-slack}

同じマシンで動く通知リレー（notify-server）を通して、エージェントの状態を Slack に送ります。リレーはこのツールキットに含まれません。トークンファイルがなければ、この hook は何もしません。

| 設定 | 必須 | 説明 |
|---|---|---|
| `${XDG_CONFIG_HOME:-$HOME/.config}/notify-server/token` | はい | リレーと共有するトークンのファイル（小文字の16進数64文字） |
| `NOTIFY_PORT` | いいえ | リレーのポート。既定は `8787` |
| `TMUX_DASHBOARD_BASE_URL` | いいえ | tmux ダッシュボードのベース URL。tmux 内では、現在のペインへのリンクを通知に追加 |

通知する状態は次のとおりです。

- 承認待ち、または回答待ち
- サブエージェントの完了待ち
- 作業完了、または応答終了

通知には、短い要約、プロジェクト名、ブランチ、短縮したセッション ID が含まれます。認証情報、URL、メールアドレス、ホームディレクトリのパスを含むと判定した行は、要約に使いません。

### tmux-agent-status.sh

tmux ウィンドウタイトルの左端に AI agent のリアルタイム稼働状態を絵文字プレフィックスで表示します。tmux 外では無音で終了します。

| イベント | Claude Code | Codex CLI | 意味 |
|---|---|---|---|
| `UserPromptSubmit` | 🔵 | 🔵 | 新しい指示の実行開始 |
| `PreToolUse` | 🔵 | 🔵 | ツール実行の開始・再開 |
| `PostToolUse` | 🔵 | 🔵 | ツール実行後も AI が処理中 |
| `Notification` | 🔔 / 💬 | 🔴 | Claude Code: 入力を求められた場合は 💬、許可の確認やその他の通知は 🔔。Codex CLI: 許可・入力待ち |
| `Stop` | 🔔 / 💬 / ⏳ / ✅ | ✅ | Claude Code: 🔔 承認待ち、💬 回答待ち、⏳ サブエージェント待ち、✅ 完了またはアイドル。Codex CLI: アイドル |

## ログ {#logs}

| ファイル | 内容 | Git 管理 |
|---|---|---|
| `logs/log_ai_mistakes.md` | `/work` の実行中にエージェントが起こしたミス | 対象 |
| `logs/log_workflow_stops.md` | ワークフローの想定外の停止と理由 | 対象 |
| `logs/auto-approve/YYYY-MM.log` | `auto-approve-readonly.sh` がブロックした操作 | 対象外 |
| `logs/native-weekly/summary.jsonl` | `python3 scripts/aggregate_native_logs.py` が追記する、週ごとのトークン数とセッション数の集計 | 対象外 |
| `logs/skill-improvement/records.jsonl` | 承認された `skill-improvement` の提案の記録 | 対象外 |

2つの Markdown ファイルは、エージェントが作業中のリポジトリに書き込みます。それ以外のファイルはツールキットの checkout にあり、gitignore の対象です。

## ステータスライン

[グローバルインストーラー](./installation#optional-global-components) で Claude Code または Codex CLI を選ぶと、選んだエージェントのステータスラインを設定できます。
