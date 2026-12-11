# tests/install/test-local-install.sh

## 目的・役割

一時 HOME と Git repository を使い、Git のグローバル設定も隔離して（`XDG_CONFIG_HOME` を一時ディレクトリ、`GIT_CONFIG_GLOBAL=/dev/null`、`GIT_CONFIG_NOSYSTEM=1`。HOME の差し替えだけでは `$XDG_CONFIG_HOME/git/ignore` の実マシンの global ignore が `git check-ignore` に混入し、install.sh が `.gitignore` 追記を省くため。issue #503）Claude・Codex 向け project-local installer と再実行を検証する。根拠: `tests/install/test-local-install.sh`。

## 主な検証

旧配置の symlink の更新、廃止済み README を指す toolkit 管理 symlink の削除、別のユーザー所有 symlink の保持、hook・指示・ignore 設定の維持と冪等性を確認する。根拠: `tests/install/test-local-install.sh:34-100`。

管理ブロックの冪等性マトリクス（新規・マーカーあり・マーカーなし旧ブロック・CRLF/末尾空白・END 欠落・END が BEGIN より前・ブロック複数・入れ子・symlink）を各2回実行し、2回目以降で md5 が不変であること、不整合ケースは入力と同一で警告が出て install が継続することを検証する。hook 設定・`.gitignore` の再実行不変も確認する。

終了時の報告は、created / appended / updated / unchanged（stdout）、不整合・`components/CLAUDE.md` 不在（stderr の `ACTION REQUIRED:`、終了コード 0）、Codex の `AGENTS.md` を stdout/stderr 別に検証し、`Installation complete.` が最終行であることも確認する。
