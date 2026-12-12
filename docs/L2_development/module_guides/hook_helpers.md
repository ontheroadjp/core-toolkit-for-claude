# hooks/lib/

hook scripts 間で共有する Bash helper 関数ライブラリ。

## ファイル一覧

| ファイル | 用途 |
|---|---|
| `approval-safety.sh` | PreToolUse hook で使う破壊的操作検出 helper |
| `session-id.sh` | セッション ID 解決 helper |
| `session-paths.sh` | `commands/*.md` から直接実行するセッションパス解決 CLI（issue #316） |
| `workflow-status.sh` | Stop の payload から workflow 状態（`approval`・`answer`・`subagent`・`complete`・`none`）を判定する helper（issue #539） |

## session-id.sh

`auto-approve-readonly.sh` と `cleanup-session.sh` の両方から `source` で読み込まれる共有 helper。

### 提供する関数

**`session_id_resolve [payload]`**

現在のセッション ID を解決する。`payload`（省略可）は hook が受け取った PreToolUse/Stop の JSON ペイロード文字列。hook 以外の文脈（`commands/*.md` の Bash スニペットなど）から呼ぶ場合は省略する。

優先順位:
1. `CLAUDE_CODE_KIT_SESSION_ID`（テスト/上書き用）
2. `CLAUDE_CODE_SESSION_ID`（Claude Code が設定するセッション ID。hook プロセスだけでなく、Bash tool が実行するシェルにも見える）
3. `payload.session_id`（hook 文脈のみ）。Codex の hook（起動パスが `.codex/hooks/` 配下）では `codex-<sha256[:16]>` に変換する。Codex の hook には `CODEX_THREAD_ID` が渡らず、Bash tool 側が手順5で `CODEX_THREAD_ID` から作る名前と一致させるため
4. `payload.transcript_path` のハッシュ（hook 文脈のみ）
5. `CODEX_THREAD_ID` のハッシュ
6. `process-<PPID>` フォールバック（弱い。呼び出し側は「未解決」として扱うこと）

**`session_id_sanitize <value>`** / **`session_id_hash_key <value>`**

`session_id_resolve` が内部で使うサニタイズ・ハッシュ helper。単体でも利用可能。

### 使い方（hook から呼び出す例）

```bash
# hook script 内で source する
. "${REPO_DIR}/components/hooks/lib/session-id.sh"

SESSION_ID="$(session_id_resolve "$payload")"
```

### commands/*.md での扱い

`components/commands/task.md` / `patch.md` / `docs-sync.md` / `git-pr.md` の Bash スニペットは、この repo の外（ユーザーの任意のプロジェクトディレクトリ）で実行されるため、このファイルを `source` しない。以前は同じ解決式（`CLAUDE_CODE_KIT_SESSION_ID` → `CLAUDE_CODE_SESSION_ID` → `CODEX_THREAD_ID` のハッシュ）を各ファイルへインライン展開していたが、この式自体が brace expansion（`${VAR}`）と代入への command substitution（`$(...)`）を含むため、worktree 隔離セッション（`/work-multi`）では Claude Code harness の worktree 隔離ガードに拒否されていた（issue #316）。現在は `session-paths.sh` 経由で `session_id_resolve` を再利用し、各ファイルは `bash .claude/hooks/lib/session-paths.sh <session-approved|session-tmp-dir>` という単一のプレーンな呼び出しのみを埋め込む。

## session-paths.sh

`commands/*.md` から `source` ではなく直接実行（`bash <path>/session-paths.sh <mode>`）するための CLI。内部で `session-id.sh` の `session_id_resolve` を再利用し、標準出力へ絶対パスを1行返す。

### モード

- `session-approved`: `components/hooks/cleanup-session.sh`/`components/hooks/auto-approve-readonly.sh` と同じ formula（`CLAUDE_CODE_KIT_SESSION_APPROVED_FILE` → `CLAUDE_CODE_KIT_SESSION_DIR` → `CLAUDE_CODE_KIT_STATE_HOME`/`XDG_STATE_HOME` の順にオーバーライドを尊重）で session-approved ファイルの絶対パスを返す。パスは repository 別（`sessions/<sid>/<repo-key>/`、tmp は `<tmp root>/<sid>/<repo-key>`）で、repository 外では exit 1（issue #515）
- `session-tmp-dir`: `CLAUDE_CODE_KIT_TMP_ROOT`（既定 `/tmp/claude-code-kit`）配下のセッション temp ディレクトリの絶対パスを返す

いずれの引数でもない場合は使い方を stderr に出力して exit 1 する。

### commands/*.md からの呼び出し例

```bash
bash .claude/hooks/lib/session-paths.sh session-approved
# Codex CLI: bash .codex/hooks/lib/session-paths.sh session-approved
```

brace expansion も代入への command substitution も含まないため、worktree 隔離セッションでも harness に拒否されない。出力された絶対パスは resolve-then-embed 規約に従い、リテラル文字列として次の Bash 呼び出しに埋め込む。

## approval-safety.sh

`auto-approve-readonly.sh` と `guard-destructive-cmd.sh` の両方から `source` で読み込まれる共有 helper。

### 提供する関数

**`approval_safety_destructive_reason <command>`**

渡した Bash コマンド文字列が破壊的操作に該当するかを判定し、該当する場合は理由文字列を stdout に出力して `return 0` する。該当しない場合は何も出力せず `return 1` する。

検出対象の操作:

| パターン | 理由 |
|---|---|
| `rm -rf /` などシステムディレクトリへの再帰削除 | システムディレクトリ破壊 |
| `dd of=/dev/*` | ブロックデバイスへの直接書き込み |
| `shred /dev/*` | ブロックデバイスの破壊的消去 |
| `wipefs` | ファイルシステムシグネチャの消去 |
| `truncate -s 0 /dev/*` | ブロックデバイスのゼロ化 |
| `mkfs.*` | ファイルシステムの作成・上書き |
| `:(){ :|: & };:` などの fork bomb | プロセス爆弾 |
| `git filter-repo`, `git filter-branch` | 履歴書き換え |
| `git push --force` / `push -f` | 強制プッシュ |
| `git reset --hard` | ハードリセット |
| `git checkout -- .`, `git restore .` | 全ファイル復元（変更破棄） |
| `git clean -f` | 未追跡ファイルの強制削除 |
| `git branch -D` | ブランチの強制削除 |
| `git stash drop`, `git stash clear` | stash の削除 |

### 使い方（hook から呼び出す例）

```bash
# hook script 内で source する
. "${REPO_DIR}/components/hooks/lib/approval-safety.sh"

# コマンドが破壊的か判定する
reason=$(approval_safety_destructive_reason "$command")
if [ -n "$reason" ]; then
    # JSON block decision を返す
    printf '{"decision":"block","reason":"%s"}\n' "$reason"
    exit 0
fi
```

## workflow-status.sh

`cleanup-session.sh` と `tmux-agent-status.sh`（`auto` モードの Stop）が `source` で読み込む共有 helper。シェルオプションは設定しない。

**`workflow_stop_state [payload]`**

Stop の payload JSON から、`approval` / `answer` / `subagent` / `complete` / `none` のいずれか1つを標準出力へ出す。

- 状態は `last_assistant_message` の最後の非空行（CR は除去）にある `[workflow-status:<state>] <要約>`（要約が空でないもの）から読む。
- `background_tasks` に実行中・待機中の subagent があるときは、`complete` と状態行なしを `subagent` にする。`approval`・`answer` は上書きしない。
- `jq` がない、payload が不正、状態行がない場合は `none`（`cleanup-session.sh` は削除せず、`tmux-agent-status.sh` は ✅）になる。

状態行の書式と語彙は `commands/work.md` の「Slack 通知に渡す状態」と `notify-slack.sh` に対応する。`notify-slack.sh` は要約の整形もするため独自のパーサを持つ。語彙を変える場合は helper と `notify-slack.sh` の両方を更新する。

```bash
# hook script 内で source する
. "${REPO_DIR}/components/hooks/lib/workflow-status.sh"
[ "$(workflow_stop_state "$payload")" = complete ] || exit 0
```

詳細: [workflow-status.sh](../../L3_implementation/components/hooks/lib/workflow-status.sh.md)
