# tests/install/test-global-install.sh

## 目的・役割

一時 HOME と Git repository を使用して、global components の installer と project-local installer の独立性を検証する。根拠: `tests/install/test-global-install.sh:1-45`。

## 主な検証

Claude と Codex の status line 設定と旧 symlink 更新、既存設定の維持、無効な選択肢の拒否、global installer が project を変更しないこと、project installer が global 設定を変更しないこと、および再実行を確認する。根拠: `tests/install/test-global-install.sh:12-45`。

## 変更履歴（git log より自動生成）

- 1bce217 chore(#558): remove Agy status-line integration
- 6085a27 refactor(#422): separate project and global installation (#423)
