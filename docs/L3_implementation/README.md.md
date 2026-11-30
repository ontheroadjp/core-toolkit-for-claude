# README.md

## 目的・役割

リポジトリの公開入口として、toolkit の機能、installation、usage、設計原則、構造と `docs/` への導線を示す。根拠: `README.md`。

## 動作と統合

`components/commands/` の workflow 仕様と `components/skills/` の Codex ラッパーを案内し、project-local と global の installer を説明する。スクリプトの L2 ガイドおよび L3 実装仕様へのリンクを持つ。root 以外のディレクトリに README は設けないという repository 方針は `CLAUDE.md` に記録される。根拠: `README.md`, `CLAUDE.md`。

## 注意事項

各 workflow の実行契約は command 仕様を参照する。README はその概要である。

## 変更履歴（git log より自動生成）

- f9dfcb3 refactor(#422): separate project and global installation
- f478d8f fix(#422): resolve installed workflow command paths
- 599b670 feat(#420): append agent instructions to the target repo CLAUDE.md/AGENTS.md in install.sh (#421)
- 752a0e5 docs: sync documentation
- 4e52078 feat: install agent assets per project (#417)
- 2d48015 refactor(#414): replace the task-manager approved-head chain with fully-serial, worktree-free implementation (#415)
- 118ab35 feat(#412): chain delegated task-manager workers on the predecessor approved PR head (#413)
- 29b88f2 feat(#404): reuse SHA-bound full-suite validation (#405)
- 9fc5b9a feat(#401): add structured work run observability (#403)
- 72a11b5 feat(#400): unify work entry point (#402)
