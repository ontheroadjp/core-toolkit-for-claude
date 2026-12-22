# `tests/commands/test-workflow-contracts.sh`

## 目的・役割

docs-sync/init-docs/task/git-pr の既存境界に加え、unified `/work` entry と ordinary/delegated `/task` の共有契約を固定文字列で検証する。

## 動作の概要

既存 HARD STOP recovery、thread rename、Ready PR publication assertionsを維持し、`/work` の preflight-before-mutation、task-manager delegation、post-delegation cleanup、shared task implementation contractを追加検証する。

根拠: `tests/commands/test-workflow-contracts.sh:1-82`

## 固定文字列検索の実装（#524）

固定文字列の検索は `contains_fixed` 関数に集約する。`rg` が利用できる環境では `rg -q --fixed-strings`、利用できない環境（GitHub-hosted runner など）では `grep -qF` を使う。どちらも固定文字列の包含判定のみで、結果は同じである。CI（`approval-hooks` job）でこのテストを実行するため、`rg` の有無に依存しない形にしている。

根拠: `tests/commands/test-workflow-contracts.sh:15-21`, `tests/commands/test-workflow-contracts.sh:28-41`, `.github/workflows/test.yml`

## 統合ポイント

`generated_paths` の未設定・空配列時に Python 処理を呼ばない契約、Step 3 と HARD STOP (C) の除外、(A)・(B) の入力、(C) の閾値、`/init-docs` が宣言に求める根拠を固定文字列で検証する。

- targets: `components/commands/work.md`, `components/commands/task.md`, `components/commands/docs-sync.md`, `components/commands/init-docs.md`, `components/commands/patch.md`, `components/commands/git-pr.md`

GitHub Actions の検証グループが共有スクリプトを参照し、ローカル検証には環境構築や公開のコマンドを含めない契約も確認する。

## 注意事項

固定文字列による責務境界testであり、GitHub操作は実行しない。

root README のみを維持する repository 方針と関連する docs ガイドの存在を検証する。 根拠: `tests/commands/test-workflow-contracts.sh:93-117`。

## 変更履歴（git log より自動生成）

- ae1e223 feat(#581): slim startup instructions and align skill and init-docs SSOT
- bba0d5f feat(#575): use agy CLI as primary PR reviewer with sub-agent fallback (#578)
- 4181dfb feat(#573): move review-and-merge source of truth to review-merge.md (#576)
- 38a7cdf fix(#570): share verification between CI and local task runs (#571)
- 7209e87 feat(#568): exclude declared generated paths from docs-sync scope checks (#569)
- b0c3157 feat(#550): limit the session-approved marker to the Phase 1 guard with release and amend (#551)
- a8351aa fix(#548): separate Phase 1 approval scope from docs-sync and later phases (#549)
- 694d2e8 feat(#545): require full CI command run and index-file candidates in task.md (#546)
- 19eebc7 refactor(#527): split task Phase 2 into PR body, docs sync, and PR creation steps (#528)
- 2173254 feat(#524): run session-state and workflow suites in CI and add concurrent two-repository case (#525)

## Approval-scope separation coverage

#548 の責務分離契約を検証する。`task.md` が docs-sync の更新対象（索引・一覧）をプランへ含めさせないこと、検証後の session-approved を書き直す手順（`task.md`・`patch.md`）が残っていないこと、`docs-sync.md` が `/task` の session-approved を参照も変更もしないことと自身のタスクリストを「docs-sync タスクリスト」と呼ぶことを固定文字列で確認する。

#550 の契約も検証する。`task.md` が session-approved を Phase 1 Step 3 のガードに限定し、Phase 2 開始時の `release` と再承認後の `amend`（hook の自動承認対象外）を定めること、verifier に番号渡しがないこと、`patch.md` が verifier を通して `release` すること、`new-issue.md` が session-approved を書かない・参照しないこと、`close-issue.md`・`review-merge.md` が親 chain を session-approved に含めないこと、verifier スクリプトが Phase 2 以降の entry と親 chain 解決を持たず `release`・`amend` を持つことを固定文字列で確認する。また #575 の AGY プライマリレビュアー・`reviewer_backend`、および #581 の起動指示スリム化（`components/CLAUDE.md` のルーティング表と `README.md` 強制読み込み廃止、`work.md` G-2 の `README.md` 非必須化、`init-docs.md` Phase 6 の旧4コマンドテンプレート削除、全 `SKILL.md` の `.codex/commands/` ハードコード不在）も検証する。

## Plan-deviation coverage

#463 の逸脱防止契約（停止・再承認、ユーザー決定事項、完了条件照合、評価誘導注記の禁止、観点2、PR テンプレート、共有 CLAUDE.md）の固定文字列を検証する。#517 以降は、Step 3.0 が Phase 1 限定であること、Phase 2 以降・リポジトリ外操作の停止・報告節が1つあること、Step 2 から親 chain と HARD STOP 時のドキュメント同期の注記が除かれていること、共有 CLAUDE.md が Phase 1 限定の原則を持つことを検証する。#498 では、HARD STOP 時のドキュメント同期が必須でありスキップ・代替が禁止されること（docs-sync.md と task.md）の固定文字列も検証する。

根拠: `tests/commands/test-workflow-contracts.sh:118-130`
