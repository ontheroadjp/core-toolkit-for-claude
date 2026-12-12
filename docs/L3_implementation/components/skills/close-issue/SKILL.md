# `components/skills/close-issue/SKILL.md`

## 目的・役割

`/close-issue` を skill として利用可能にする薄い wrapper。workflow 定義は `components/commands/close-issue.md` を唯一の source of truth とする。

根拠: `components/skills/close-issue/SKILL.md:1-28`

## 動作概要

command specification を読み、再解釈せずに実行する。

## 重要な設計判断

command と skill に別々の workflow を持たせず仕様差分を防ぐ。確認を挟まず、呼び出し元が merge 後に解決して渡した番号以外は close せず報告する（#550。以前は plan で承認済みの番号）。

## 統合ポイント

- source of truth: `components/commands/close-issue.md`
- 配布: `install.sh` が `components/skills/*/` を symlink する

## 注意事項・既知の制限

`/work` 経由では起動されない。

## 変更履歴（git log より自動生成）

- b7ba81a feat(#550): limit the session-approved marker to the Phase 1 guard with release and amend
- 390bb31 feat(#510): check parent Done Criteria before closing it in close-issue (#511)
- dca08bd feat(#491): add close-issue command that closes issues and parent chains (#494)
