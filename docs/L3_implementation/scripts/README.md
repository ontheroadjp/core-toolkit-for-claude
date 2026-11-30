# scripts/README.md

## 目的・役割

`scripts/README.md` は scripts の説明を保持する。配布用 shell scripts は `components/scripts/`、global status line 資産は `components_global/scripts/` に移動しているため、同 README の旧パスの説明は現行配置と一致しない。ログ分析用 Python scripts は `scripts/` に残る。根拠: `scripts/README.md`, `install.sh:24-29`, `install_global.sh:22-30`。

## 未確認事項

`scripts/README.md` 自体の記述更新は source README の変更に当たるため、この documentation-only 同期では未実施。確認先: `scripts/README.md` と各実行ファイル。
