# README.md

## 目的・役割

リポジトリの公開入口として、toolkit の機能、installation、usage、設計原則、構造と `docs/` への導線を示す。根拠: `README.md`。

## 動作と統合

`components/commands/` の workflow 仕様と `components/skills/` の Codex ラッパーを案内し、project-local と global の installer を説明する。スクリプトの L2 ガイドおよび L3 実装仕様へのリンクを持つ。root 以外のディレクトリに README は設けないという repository 方針は `CLAUDE.md` に記録される。根拠: `README.md`, `CLAUDE.md`。

## 注意事項

各 workflow の実行契約は command 仕様を参照する。README はその概要である。

## 変更履歴（git log より自動生成）

- bb13873 feat(#517): fix a delivery-target snapshot in the verifier and compare it before remote writes
- 9c41f93 feat(#516): add session-approved verifier with verification marker and hook check (#522)
- 526573e feat(#489): remove the access log hooks and analyzer (#502)
- 324d1c8 feat(#488): remove the token-usage log, hook, and analyzer (#501)
- 1883482 feat(#486): retire the hazard-scan analysis and hazard triage command (#500)
- f5538de feat(#485): log only blocked auto-approve decisions and retire the analyzer (#497)
- 6ff841c feat(#484): remove the work-run observability feature (#496)
- a972576 feat(#492): set blocked_by dependencies in new-issue batches (#495)
- dca08bd feat(#491): add close-issue command that closes issues and parent chains (#494)
- 3891009 feat(#477): approve GitHub and push scope with work plans (#478)
