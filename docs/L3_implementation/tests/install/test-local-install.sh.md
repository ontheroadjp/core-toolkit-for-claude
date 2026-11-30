# tests/install/test-local-install.sh

## 目的・役割

一時 HOME と Git repository を使い、Claude・Codex 向け project-local installer と再実行を検証する。根拠: `tests/install/test-local-install.sh`。

## 主な検証

旧配置の symlink の更新、廃止済み README を指す toolkit 管理 symlink の削除、別のユーザー所有 symlink の保持、hook・指示・ignore 設定の維持と冪等性を確認する。根拠: `tests/install/test-local-install.sh:34-100`。
