# Antigravity (`agy`) 向け core-toolkit-for-claude 設定ガイド

Antigravity CLI（`agy`）と Antigravity App で toolkit のスキルと対応フックを利用するためのガイドです。CLI 用のステータスラインも設定できます。

`agy` を `/work` のコンテナ worker として使う場合（`/work --agent agy`）の準備は、[Project-local スクリプトの利用ガイド](project_scripts.md) の「コンテナ worker の準備と利用」を参照してください。このガイドの設定は不要です。

---

## ファイル構成

```text
agy/
├── install_for_agy.sh       # skills.json / hooks.json / statusline.sh の自動インストーラー
├── statusline.sh            # Antigravity CLI 向けカスタムステータスバー描画スクリプト
├── hooks.json               # Antigravity 形式のフック設定（~/.gemini/config/hooks.json へマージ）
└── hooks/
    └── agy-adapter.sh       # Antigravity <-> Claude Code 互換フック変換アダプター
```

---

## Antigravity (`agy`) の仕組みと制約

### 1. Skills の読み込みと `escapes workspace root` 制約

- Antigravity はワークスペース内の `.agents/skills/`（後方互換で `.agent/skills/`）およびグローバルの `~/.gemini/config/skills/` を1階層のみスキャンします。
- **制約**: ワークスペース内（`.agents/skills/` のシンボリックリンクや `.agents/skills.json`）から **workspace root の外にあるパス** を参照すると、セキュリティ境界チェックにより拒否されます（`path "..." escapes workspace root "..."`）。
- **解決策**: 外部の共通リポジトリ（`core-toolkit-for-claude`）を symlink せずそのまま参照するには、グローバルマニフェスト **`~/.gemini/config/skills.json`** を使用します。

### 2. Hooks のスキーマと入出力契約の違い

Antigravity の `hooks.json` は Claude Code / Codex 形式とは互換性がありません。

| 項目 | Claude Code / Codex | Antigravity (`agy`) |
| --- | --- | --- |
| トップレベルキー | `"hooks": { ... }` | 任意のフック名（例: `"core-toolkit": { ... }`） |
| `Stop` / `PreInvocation` 構造 | `matcher` + `hooks` でネスト | **フラットなハンドラ配列**（`matcher` ラッパー不可） |
| `PreToolUse` / `PostToolUse` | `matcher` + `hooks` | `matcher` + `hooks`（正規表現でツール名にマッチ） |
| ツール名 | `Bash`, `Read`, `Write`, `Edit` | `run_command`, `read_file`, `write_file`, `edit_file` |
| イベント名 | `PermissionRequest`, `UserPromptSubmit`, `Notification` あり | 左記は存在しない（`PreToolUse`, `PreInvocation`, `PostToolUse`, `Stop` を使用） |
| stdin JSON | snake_case（`tool_name`, `tool_input`, `session_id`, `last_assistant_message`） | camelCase（`toolCall.name`, `toolCall.args`, `conversationId`, `transcriptPath`） |
| stdout JSON (`PreToolUse`) | `approve` / `block` / 判定なし | `auto_approve` は自動承認、`allow` は通常の権限チェック、`deny` は拒否、`ask` は確認 |
| `Stop` 時の直前応答 | `last_assistant_message` が渡される | 渡されないため、`transcriptPath`（`transcript.jsonl`）の最新 `PLANNER_RESPONSE` から抽出して補完 |

`hooks/agy-adapter.sh` が対応表に記載したフックの入出力を変換し、`core-toolkit-for-claude/components/hooks/` 配下の既存スクリプトをそのまま呼び出します。

### 3. フック設定の保護境界

Antigravity のセキュリティ仕様により、エージェント自身からは `~/.gemini/config/hooks/` や `hooks.json` への書き込みが禁止されています。そのため、以下のインストール手順はユーザー自身のターミナルから実行してください。

### 4. Status Bar（`statusLine`）の仕組み

- Antigravity CLI は `~/.gemini/antigravity-cli/settings.json` の `statusLine.command` を状態変化ごとに実行し、**リアルタイムのセッション状態 JSON を stdin に渡します**（`model`, `cycle_mode`, `context_window`, `quota` 等）。
- 従来の `setup_statusline_for_agy.sh`（`~/.local/bin/agy-rate-status`）は stdin を読まず存在しない `~/.cache/agy/rate_limit.json` を参照していたため、常に `5h: --% | W: --%` となっていました。
- `agy/statusline.sh` は Antigravity CLI が渡す stdin JSON を直接パースし、モード・モデル名・コンテキスト使用率（`CTX:%`）と各 Quota バケットの残量%・リセット時刻を描画します（`3p-weekly` の後ろで2段目へ改行します）。

### 5. セッション ID

Antigravity の公式資料には、`run_command` のシェルに会話 ID が渡るという記載がない。そのため `agy` で `/work` を動かす場合は、`/work` が開始時に ID を1つ決め、toolkit のスクリプトを実行するたびに `CLAUDE_CODE_KIT_SESSION_ID` として渡す。フックは `conversationId` を使うため、この ID とは一致しない。承認済みの操作でも確認が出ることがあり、完了後の承認記録も自動では削除されない。

根拠: `components/commands/work.md`（「親のセッション ID」節）, `agy/hooks/agy-adapter.sh`

---

## 各フックの対応表

| `agy-adapter.sh` モード | 呼び出す toolkit スクリプト | 発火イベント | 役割 |
| --- | --- | --- | --- |
| `guard-destructive` | `guard-destructive-cmd.sh` | `PreToolUse` (`run_command`) | 破壊的コマンド、環境変数の一括出力、ガードが判定できない場合を `deny` でブロック |
| `auto-approve` | `auto-approve-readonly.sh` | `PreToolUse` (`run_command\|read_file\|write_file\|edit_file`) | 承認済みの操作を `auto_approve`、危険な操作を `deny`、判断不能な操作を `ask`（通常確認）へ振り分け |
| `tmux-working` | `tmux-agent-status.sh 🔵` | `PreInvocation`, `PreToolUse`, `PostToolUse` | 処理中の tmux ウィンドウタイトルを `🔵` に更新 |
| `tmux-stop` | `tmux-agent-status.sh auto` | `Stop` | `transcript.jsonl` の最終応答から `[workflow-status:...]` を判定し、`🔔`/`💬`/`⏳`/`✅` に更新 |
| `cleanup-session` | `cleanup-session.sh` | `Stop` | `[workflow-status:complete]` 時にセッション承認状態を削除 |
| `notify-slack` | `notify-slack.sh` | `Stop` | ローカル通知リレー設定時（`~/.config/notify-server/token` が存在する場合）に Slack 通知を送信 |

---

## インストール手順

### 前提条件

- `bash` と `jq` がインストールされていること。
- 対象 Git リポジトリのルートで、先に toolkit の `install.sh` を実行していること。たとえば `/work` は `.codex/commands/work.md` と `.codex/scripts/worktree-status.sh` を参照します。

Antigravity は `.agents/` 配下のスキルを読み込みますが、ワークスペース外を指す symlink は読み込み時に拒否します。この構成ではスキルをグローバルの `skills.json` に登録し、Antigravity 形式のフックをアダプターで既存の toolkit フックに接続します。ワークフローが参照するコマンド、スクリプト、テンプレートは、対象リポジトリに `install.sh` で配置したものを使います。

### インストーラーの実行

toolkit のルートから実行します。パスを省略すると、インストーラー自身がある checkout の toolkit を使います。

```bash
./agy/install_for_agy.sh --dry-run
./agy/install_for_agy.sh

# 別の toolkit checkout のスキルとフックを使う場合
./agy/install_for_agy.sh --toolkit-dir /path/to/core-toolkit-for-claude
```

インストーラーは既存の JSON 設定を検証してから、グローバルの `skills.json` と `hooks.json` に登録します。CLI の `statusLine` が未設定で、専用ファイル名が空いている場合は `core-toolkit-statusline.sh` を配置します。既存のステータスライン設定と旧版の `statusline.sh` は保持します。

設定ファイルが symlink の場合や、配置先に内容の異なるアダプターがある場合は、設定を書き換える前に停止します。既存の `core-toolkit` フックグループには、配布設定にあるハンドラだけを追加します。

### 反映と動作確認

1. Antigravity CLI（`agy`）内で以下を実行します：
   - `/skills reload` → `/skills` で `core-toolkit-for-claude` のスキルが表示されることを確認
   - `/hooks` で `core-toolkit` の各フック（`PreInvocation`, `PreToolUse`, `PostToolUse`, `Stop`）がエラーなく一覧に表示されることを確認
2. ログにエラーが出ていないか確認します：
   ```bash
   grep -E "customization\.go|hooks\.go" ~/.gemini/antigravity-cli/cli.log | tail -n 20
   ```

---

## トラブルシューティング

### 模擬ペイロードによる単体テスト

フックが意図どおり判定を返しているか、ターミナルから直接テストできます：

```bash
# 破壊的コマンドが deny になること
echo '{"hookEventName":"PreToolUse","conversationId":"test-1","cwd":"'"$PWD"'","toolCall":{"name":"run_command","args":{"CommandLine":"git reset --hard"}}}' \
  | ~/.gemini/config/hooks/agy-adapter.sh guard-destructive

# 読み取り専用コマンドが auto_approve になること
echo '{"hookEventName":"PreToolUse","conversationId":"test-1","cwd":"'"$PWD"'","toolCall":{"name":"run_command","args":{"CommandLine":"ls -la"}}}' \
  | ~/.gemini/config/hooks/agy-adapter.sh auto-approve

# 通常の削除コマンドが ask（確認プロンプト）になること
echo '{"hookEventName":"PreToolUse","conversationId":"test-1","cwd":"'"$PWD"'","toolCall":{"name":"run_command","args":{"CommandLine":"rm /tmp/foo"}}}' \
  | ~/.gemini/config/hooks/agy-adapter.sh auto-approve
```

### 一時的にフックだけ無効化したい場合

`~/.gemini/config/hooks.json` の `"core-toolkit"` オブジェクト直下に `"enabled": false` を追加すると、ファイルを消さずに全フックを停止できます。

```json
{
  "core-toolkit": {
    "enabled": false,
    ...
  }
}
```

---

## アンインストール

既存の他設定を残したまま `core-toolkit` 関連のエントリだけを削除します：

```bash
./agy/install_for_agy.sh --uninstall
```

別の checkout を指定してインストールした場合は、アンインストールにも同じ `--toolkit-dir` を指定してください。CLI の `statusLine` はこのインストーラーが設定する値と一致する場合に削除します。変更済みの補助スクリプトや旧版のステータスラインは保持します。
