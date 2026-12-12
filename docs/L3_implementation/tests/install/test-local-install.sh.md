# tests/install/test-local-install.sh

## 目的・役割

一時 HOME と Git repository を使い、Git のグローバル設定も隔離して（`XDG_CONFIG_HOME` を一時ディレクトリ、`GIT_CONFIG_GLOBAL=/dev/null`、`GIT_CONFIG_NOSYSTEM=1`。HOME の差し替えだけでは `$XDG_CONFIG_HOME/git/ignore` の実マシンの global ignore が `git check-ignore` に混入し、install.sh が `.gitignore` 追記を省くため。issue #503）Claude・Codex 向け project-local installer と再実行を検証する。根拠: `tests/install/test-local-install.sh`。

## 主な検証

旧配置の symlink の更新、toolkit 配下を指すリンク切れ symlink（廃止済み README の旧リンクを含む）の削除、toolkit 外を指すリンク切れ・有効な symlink・通常ファイルの保持、hook・指示・ignore 設定の維持と冪等性を確認する。削除済み hook（`log-access-tool.sh`・`log-token-usage.sh`）の登録が `settings.local.json` から除去され、実体のある hook とユーザー独自 hook は残り、再実行で変化しないことも確認する（issue #512）。根拠: `tests/install/test-local-install.sh:34-115`, `tests/install/test-local-install.sh:101-135`。

管理ブロックの冪等性マトリクス（新規・マーカーあり・マーカーなし旧ブロック・CRLF/末尾空白・END 欠落・END が BEGIN より前・ブロック複数・入れ子・symlink）を各2回実行し、2回目以降で md5 が不変であること、不整合ケースは入力と同一で警告が出て install が継続することを検証する。hook 設定・`.gitignore` の再実行不変も確認する。

Claude Code の Notification hook が matcher `^(?!idle_prompt$).*` で登録され（`idle_prompt` だけを除外し他タイプは通すことを jq の正規表現でも確認）、Stop の tmux hook が `auto`、旧登録（`🔴`・`✅`）が残らないこと、Codex は `matcher: ''` と明示アイコンのままであることを確認する。旧形式（catch-all matcher と旧 tmux 登録）からの移行、移行後の再実行不変、ユーザー独自 hook と他 hook と同居する group の `matcher` が変わらないことも検証する（issue #537）。

終了時の報告は、created / appended / updated / unchanged（stdout）、不整合・`components/CLAUDE.md` 不在（stderr の `ACTION REQUIRED:`、終了コード 0）、Codex の `AGENTS.md` を stdout/stderr 別に検証し、`Installation complete.` が最終行であることも確認する。

`scripts/verify-session-approved.sh` と `scripts/check-delivery-snapshot.sh`（issue #517）が Claude Code・Codex CLI の `scripts/` に symlink されることも確認する（issue #516）。

## 変更履歴（git log より自動生成）

- 720313d fix(#537): skip idle_prompt in Notification hooks and align tmux icons with Slack
- 0cee701 feat(#535): install both agents and symlink AGENTS.md to CLAUDE.md (#536)
- 0f71da3 docs(#517): narrow deviation rule and Step 2 plan scope to Phase 1 (#523)
- 9c41f93 feat(#516): add session-approved verifier with verification marker and hook check (#522)
- 9ccb8df fix(#512): prune stale hook registrations on install (#513)
- 9b5bac0 feat(#508): remove broken toolkit symlinks on install (#509)
- c287970 fix(#503): stabilize the three always-failing tests (#504)
- 42bb4eb feat(#461): report agent instructions result at end of install (#462)
- 8431541 fix(#459): make agent instructions install idempotent and non-destructive (#460)
- 6085a27 refactor(#422): separate project and global installation (#423)
