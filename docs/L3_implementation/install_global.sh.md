# install_global.sh

## 目的・役割

ユーザー環境全体に導入する components の独立した入口。現在は Claude Code・Codex CLI の status line を選択して設定する。Git repository は不要。根拠: `install_global.sh:1-13`。

## 動作と統合

Claude と Codex はそれぞれ `components_global/scripts/setup_statusline_for_claude.sh`、`setup_statusline_for_codex.sh` を実行する。project-local toolkit 設定は `install.sh` に分離される。根拠: `install_global.sh:6-13`, `install.sh:127-215`。

`tests/install/test-global-install.sh` は各選択肢、既存設定の維持、旧リンク更新と project-local installer との独立性を検証する。

## 変更履歴（git log より自動生成）

- 1bce217 chore(#558): remove Agy status-line integration
- 6085a27 refactor(#422): separate project and global installation (#423)
