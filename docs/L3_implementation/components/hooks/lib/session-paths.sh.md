# components/hooks/lib/session-paths.sh specification

## 目的・役割

`components/hooks/lib/session-paths.sh` は `components/commands/*.md`（`/task`・`/patch`・`/docs-sync`・`/git-pr`）が session-approved ファイルおよび SESSION_TMP_DIR の絶対パスを取得するための直接実行 CLI である。`components/hooks/lib/session-id.sh` の `session_id_resolve` を内部で再利用する。

根拠: `components/hooks/lib/session-paths.sh:1-35`, issue #316

## 動作の概要

`bash <path>/session-paths.sh <mode>` として実行する（`source` はしない）。自分自身の symlink を `readlink` してこの repo 内の実体ディレクトリを解決し、同じディレクトリの `session-id.sh` を `source` する。`mode` に応じて標準出力へ絶対パスを1行返す:

- `session-approved`: `components/hooks/cleanup-session.sh`/`components/hooks/auto-approve-readonly.sh` と同一の formula（`CLAUDE_CODE_KIT_SESSION_APPROVED_FILE` → `CLAUDE_CODE_KIT_SESSION_DIR` → `CLAUDE_CODE_KIT_STATE_HOME`/`XDG_STATE_HOME` の順にオーバーライドを尊重）で session-approved ファイルの絶対パスを返す
- `session-tmp-dir`: `CLAUDE_CODE_KIT_TMP_ROOT`（既定 `/tmp/claude-code-kit`）配下のセッション temp ディレクトリの絶対パスを返す
- `session-verified`: `session-approved` と同じ場所の検証マーカー（`<session-approved>.verified`、issue #516）の絶対パス。`CLAUDE_CODE_KIT_SESSION_APPROVED_FILE` override にも追従する
- `delivery-snapshot`: 配送先スナップショット（`<session-approved>.verified.delivery-snapshot`、issue #517）の絶対パス。マーカーのパス接頭辞を共有するため、hook のマーカー保護（Write は block、Edit は確認）がそのまま及ぶ
- `approved-scope`: Phase 1 承認範囲ブロック `<session-tmp-dir>/approved-scope.txt` の絶対パス（AI が書き `verify-session-approved.sh` が読む）
- それ以外（引数なし・不明な引数）: 使い方を stderr に出力して exit 1

根拠: `components/hooks/lib/session-paths.sh:11-35`

## 重要な設計判断

### 直接実行の CLI として設計した理由（issue #316）

以前は `components/commands/*.md` の8箇所（6ファイル）が `session_id_resolve` と同じ解決式を Bash スニペットとしてインライン展開していた。この式は brace expansion（`${VAR}`）と代入への command substitution（`$(...)`）を含んでおり、`/work-multi` の worktree 隔離セッションでは Claude Code harness の worktree 隔離ガードが「worktree の外に影響しないことを静的に検証できない」としてコマンド自体を拒否していた（harness 側の一般的な安全策であり、この repo の hooks とは独立）。

対策として、解決ロジックを1つのスクリプトに集約し、`components/commands/*.md` 側は `bash ~/.claude/hooks/lib/session-paths.sh <mode>`（Codex: `~/.codex/...`）という brace expansion も代入への command substitution も含まない単一のプレーンな呼び出しのみを埋め込む方式にした。出力された絶対パスは CLAUDE.md の resolve-then-embed 規約に従い、後続の Bash 呼び出しへリテラル文字列として埋め込む。

### `session-tmp-dir` にもオーバーライド（`CLAUDE_CODE_KIT_TMP_ROOT`）を追加した理由

`components/hooks/auto-approve-readonly.sh` は `SESSION_TMP_ROOT="${CLAUDE_CODE_KIT_TMP_ROOT:-/tmp/claude-code-kit}"` というオーバーライドを既に持っていたが、`components/commands/*.md` 側のインライン式は `/tmp/claude-code-kit/${SESSION_ID}` を固定でハードコードしており、このオーバーライドを無視するドリフトが生じていた。集約に合わせてこのドリフトも解消した。

### `components/hooks/auto-approve-readonly.sh`/`components/hooks/cleanup-session.sh` と同様の自己位置解決を使う理由

`session-paths.sh` は `~/.claude/hooks/lib/session-paths.sh` として symlink されて実行される。`BASH_SOURCE[0]` を `readlink` して実体の repo パスを得ることで、同じディレクトリに存在する `session-id.sh` を相対パスで確実に `source` できる（`session-id.sh` 自体を別途 symlink する必要はないが、`install.sh` は一貫性のため `components/hooks/lib/*.sh` を丸ごと symlink する）。

根拠: `components/hooks/lib/session-paths.sh:14-19`, `components/hooks/auto-approve-readonly.sh:33-47`, `components/hooks/cleanup-session.sh:7-13`

## 統合ポイント

- 呼び出し元: `components/commands/task.md`、`components/commands/patch.md`、`components/commands/docs-sync.md`、`components/commands/git-pr.md`（いずれも `bash <installed-path>/session-paths.sh <mode>` として直接実行）
- 呼び出すもの: `components/hooks/lib/session-id.sh`（`session_id_resolve` を `source` して利用）
- インストール: `install.sh` が `components/hooks/lib/*.sh` を `~/.claude/hooks/lib/` と `~/.codex/hooks/lib/` の両方へ symlink する

## 注意事項・既知の制限

- `session_id_resolve` に payload を渡さない（`components/commands/*.md` の Bash コンテキストには PreToolUse/Stop hook のペイロードが存在しないため、優先順位の 3・4 番目は常にスキップされる）
- セッション ID が解決できない場合でも `process-<PPID>` フォールバックにより何らかの値は返る点は `session-id.sh` と同じ。呼び出し側（`components/commands/*.md`）はコマンドの失敗（非ゼロ終了）のみを「未解決」として扱う設計になっている

## repository 別パス（issue #515）

`session-approved` は `sessions/<sid>/<repo-key>/session-approved`、`session-tmp-dir` は `<tmp root>/<sid>/<repo-key>` を返す。repo-key は `repo_key_resolve "$PWD"`。repository を解決できない場合は stderr にメッセージを出して exit 1（呼び出し側 command は該当処理をスキップする）。`CLAUDE_CODE_KIT_SESSION_APPROVED_FILE` 指定時は最優先でそのまま返す。

根拠: `components/hooks/lib/session-paths.sh:21-50`

## 変更履歴（git log より自動生成）

- bb13873 feat(#517): fix a delivery-target snapshot in the verifier and compare it before remote writes
- 9c41f93 feat(#516): add session-approved verifier with verification marker and hook check (#522)
- b5bacb2 feat(#515): separate session-approved and session tmp dir per repository (#521)
- 6085a27 refactor(#422): separate project and global installation (#423)
