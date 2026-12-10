# README.md

## 目的・役割

リポジトリの公開入口として、toolkit の機能、installation、usage、設計原則、構造と `docs/` への導線を示す。根拠: `README.md`。

## 動作と統合

`components/commands/` の workflow 仕様と `components/skills/` の Codex ラッパーを案内し、project-local と global の installer を説明する。スクリプトの L2 ガイドおよび L3 実装仕様へのリンクを持つ。root 以外のディレクトリに README は設けないという repository 方針は `CLAUDE.md` に記録される。根拠: `README.md`, `CLAUDE.md`。

## 注意事項

各 workflow の実行契約は command 仕様を参照する。README はその概要である。

## 変更履歴（git log より自動生成）

- 94935f2 feat(#484): remove the work-run observability feature
- a972576 feat(#492): set blocked_by dependencies in new-issue batches (#495)
- dca08bd feat(#491): add close-issue command that closes issues and parent chains (#494)
- 3891009 feat(#477): approve GitHub and push scope with work plans (#478)
- 85d9414 feat(#475): complete standalone init-docs through merge and local sync (#476)
- 2bf99da feat(#471): let AI agents auto-append to mistake and workflow-stop logs (#472)
- 42bb4eb feat(#461): report agent instructions result at end of install (#462)
- 8431541 fix(#459): make agent instructions install idempotent and non-destructive (#460)
- 179997d feat(#449): add standalone /review-merge command and skill (#450)
- 1e3a4cc feat(#445): parent agent reviews and merges Ready PRs; remove git-pr-merge, review-resolve, codex-review (#446)
