# `tests/commands/test-workflow-contracts.sh`

## 目的・役割

docs-sync/init-docs/task/git-pr の既存境界に加え、unified `/work` entry と ordinary/delegated `/task` の共有契約を固定文字列で検証する。

## 動作の概要

既存 HARD STOP recovery、thread rename、Ready PR publication assertionsを維持し、`/work` の preflight-before-mutation、task-manager delegation、post-delegation cleanup、shared task implementation contractを追加検証する。

根拠: `tests/commands/test-workflow-contracts.sh:1-82`

## 統合ポイント

- targets: `components/commands/work.md`, `components/commands/task.md`, `components/commands/docs-sync.md`, `components/commands/init-docs.md`, `components/commands/patch.md`, `components/commands/git-pr.md`

## 注意事項

固定文字列による責務境界testであり、GitHub操作は実行しない。

root README のみを維持する repository 方針と関連する docs ガイドの存在を検証する。 根拠: `tests/commands/test-workflow-contracts.sh:93-117`。

## 変更履歴（git log より自動生成）

- e5d3bee feat(#467): disclose docs-sync HARD STOP recovery in /task plan
- 49912d0 feat(#463): prevent silent deviation from the approved plan in /task (#464)
- 1e3a4cc feat(#445): parent agent reviews and merges Ready PRs; remove git-pr-merge, review-resolve, codex-review (#446)
- 5dd8ef3 fix(#443): remove additional-changes prompt before docs-sync in /task (#444)
- 6085a27 refactor(#422): separate project and global installation (#423)
- 4e52078 feat: install agent assets per project (#417)
- abe4573 feat(#410): consolidate the shared work-run event contract into work.md (#411)
- 9fc5b9a feat(#401): add structured work run observability (#403)
- 72a11b5 feat(#400): unify work entry point (#402)
- 3aca4ca refactor(#362): reuse shared narrowed-read verification principle (#396)

## Work-run coverage

work-run start/terminal emit、task issue state、git-pr correlationの固定文字列contractを検証し、workflow owner境界からinstrumentationが脱落する回帰を防ぐ。

根拠: `tests/commands/test-workflow-contracts.sh:68-71`

## Plan-deviation coverage

#463 の逸脱防止契約（停止・再承認、ユーザー決定事項、完了条件照合、評価誘導注記の禁止、観点2、PR テンプレート、共有 CLAUDE.md）の固定文字列を検証する。あわせて #467 の、task.md Step 2 の docs-sync HARD STOP 復旧注記（承認で範囲に含まれ Step 3.0 の逸脱に当たらない）の存在も検証する。

根拠: `tests/commands/test-workflow-contracts.sh:118-130`
