# install.sh

## 目的・役割

対象 Git repository の root で Claude Code または Codex CLI の toolkit 資産を project-local に導入する。global components は別の `install_global.sh` が担当する。根拠: `install.sh:5-10`, `install.sh:149-182`, `install_global.sh:22-30`。

## 動作と統合

- `components/commands/`・`hooks/`・指定された workflow scripts・`skills/`・`templates/` を選択 agent の `.claude/` または `.codex/` に symlink する。旧パスを指す symlink も再実行時に更新される。根拠: `install.sh:13-29`, `install.sh:149-173`。
- 廃止済みの README を指す旧 symlink は、toolkit 配下の旧配置または現配置へのリンクに限って削除する。利用者が所有する別のファイル・リンクは保持する。根拠: `install.sh:31-52`。
- `components/CLAUDE.md` を `CLAUDE.md` または `AGENTS.md` の管理ブロックに書き、既存内容と symlink を保持する。根拠: `install.sh:127-147`。
- `jq` がある場合に project-local hook を登録し、生成物を `.gitignore` に追加する。既存の一致する hook と ignore entry は重複させない。根拠: `install.sh:54-125`。
- home directory の設定・旧 global hook は変更しない。status line は `install_global.sh` を別途実行する。根拠: `install.sh:1-184`, `tests/install/test-global-install.sh`。

## 検証

`bash tests/install/test-install.sh` と `bash tests/install/test-global-install.sh` は旧リンクの更新、両 agent、既存指示の維持、および global/project 設定の独立性を検証する。
