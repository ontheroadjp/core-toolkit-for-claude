# test-session-paths.sh specification

## 目的・役割

`tests/hooks/test-session-paths.sh` は `components/hooks/lib/session-paths.sh`（issue #316）の functional test である。session-approved/session-tmp-dir 両モードの既定 formula、オーバーライド環境変数の優先順位、symlink 経由実行、不正引数時の異常終了、Codex で hook 側（payload.session_id）と Bash tool 側（CODEX_THREAD_ID）が同じ state パスになること（issue #541）を検証する。

根拠: `tests/hooks/test-session-paths.sh:1-10`

## 動作の概要

一時ディレクトリを作成し、`components/hooks/lib/session-paths.sh` を対象スクリプトとして直接実行する。各ケースの標準出力を `assert_eq` で期待値と比較する。

根拠: `tests/hooks/test-session-paths.sh:4-20`

## 主要な判定ロジック・フロー

- `session-approved`: 既定 formula（`CLAUDE_CODE_KIT_STATE_HOME` 反映）、`CLAUDE_CODE_KIT_SESSION_DIR` オーバーライド、`CLAUDE_CODE_KIT_SESSION_APPROVED_FILE` オーバーライド（最優先）を検証する
- `session-tmp-dir`: 既定ルート（`/tmp/claude-code-kit`）、`CLAUDE_CODE_KIT_TMP_ROOT` オーバーライドを検証する
- symlink 経由実行: `~/.claude/hooks/lib/session-paths.sh` のようにインストール後の symlink 経由で呼ばれても正しく自己位置解決できることを検証する（`install.sh` が実際に作る配置を模倣）
- 引数なし・不明な引数の場合に非ゼロ終了することを検証する

根拠: `tests/hooks/test-session-paths.sh:37-100`

- `session-verified`（マーカーが session-approved と同じ場所・override に追従）と `approved-scope`（session tmp 配下）の解決、repository 外での失敗を検証する（issue #516）。

## 重要な設計判断

`components/hooks/auto-approve-readonly.sh`/`components/hooks/cleanup-session.sh` が既にサポートしているオーバーライド環境変数を `session-paths.sh` が正しく反映することは、`components/commands/*.md` インライン式が同オーバーライドを無視していたドリフトバグ（issue #316）の再発防止として特に重要なため、各オーバーライドを個別ケースとして固定した。

## 統合ポイント

- test target: `components/hooks/lib/session-paths.sh`
- execution: `bash tests/hooks/test-session-paths.sh`
- 関連: `tests/hooks/test-approval-hooks.sh`（`components/hooks/auto-approve-readonly.sh`/`components/hooks/cleanup-session.sh` 自体の formula を検証。本テストは `session-paths.sh` が同じ formula を再現していることを検証する）

## 注意事項・既知の制限

- CI（`.github/workflows/test.yml`）には未登録。`tests/hooks/test-approval-hooks.sh` のみが CI 対象で、本テストは他の `tests/install/`・`tests/scripts/` 配下のテストと同様、手動実行が前提

## 変更履歴（git log より自動生成）

- 1bab5c8 fix(#541): resolve the Codex hook session id to the same name the Bash tool uses
- 0f71da3 docs(#517): narrow deviation rule and Step 2 plan scope to Phase 1 (#523)
- 9c41f93 feat(#516): add session-approved verifier with verification marker and hook check (#522)
- b5bacb2 feat(#515): separate session-approved and session tmp dir per repository (#521)
- 6085a27 refactor(#422): separate project and global installation (#423)
- e7d5698 fix(#316): resolve session paths via hooks/lib/session-paths.sh to survive worktree-isolated harness guard
