# `components/commands/work.md`

## 目的・役割

単一 issue と2〜3件の複数 issue の唯一の実装入口であり、atomic preflight、workspace/stash ownership、project-wide context、routing、最終 cleanup を一元管理する。

根拠: `components/commands/work.md:1-11`

## 動作の概要

1. Phase 0 は入力形式、repository/auth/profile、workspace、全 issue の state・label・dependency・既存作業を read-only で検証する。1件でも不正なら mutation 前に invocation 全体を止める。
2. parent issue は runnable child を報告して終了し、適格な単一 issue に完全一致の `agenda` label があれば Phase 0 で `/mtg` へ委譲する。
3. Phase 1 は main/worktree branch と dirty workspace を扱い、profile・README・primary investigation doc から project context を一度だけ作る。
4. 単一 work は通常 `/task` または `/patch`、2〜3件は complete handoff とともに internal `/task-manager` へ委譲する。
5. 委譲終了後は `/work` が owned worktree cleanup と、自ら作成した stash の復元を行う。

根拠: `components/commands/work.md:13-153`

## 主要な判定ロジック

- issue token は `^#[1-9][0-9]*$`、重複なし、最大3件。
- 複数入力で1件でも完全一致の `agenda` label があれば、該当 issue を報告し、変更操作の前にバッチ全体を停止する。未解決の open blocker、management child、conflicting work も停止条件となる。native dependency が取得できない場合は推測しない。
- `main` と `worktree-` branch は新規作業、それ以外は単一 issue の再開。複数 issue は既存 work branch 上で開始しない。
- multi-issue `/patch` は扱わず、accepted issue はすべて delegated `/task` worker へ進む。

根拠: `components/commands/work.md:17-50`, `components/commands/work.md:98-135`

## 重要な設計判断

- 全 issue の validation を project investigation と mutation より前に置き、batch の部分着手を防ぐ。
- project-wide evidence は session owner が一度だけ取得し、delegated worker は具体的な missing/stale/base-drift 理由なしに再読しない。
- cleanup と stash restoration を `/work` に残し、worker failure や partial delivery 時も ownership を一意にする。
- 単一 issue の `/task` は Ready PR 作成後に親が `task.md` Phase 3（新規サブエージェントレビュー最大3回 → squash merge → ローカル main 取り込み）を行い、複数 issue は `/task-manager` が同 Phase 3 を親として入力順に行う。`/work` は plan approval wait の relay のみを仲介する（Ready PR の承認ゲートはない）。
- single agenda routing、parent-child selection、worktree prefix classification は既存の安全境界を維持する。

## GitHub・push の確認結果

G-2 で GitHub の操作先と予定ブランチ、全 push URL と設定元、送信され得るタグやサブモジュールを読み取りで調べる。`/patch` は `git_delivery_context` を作業プランに含め承認を得る。`/task` では plan 項目にせず、verifier が同じ観測項目を配送先スナップショットとして固定し、各リモート書き込みの直前に `check-delivery-snapshot.sh` が比較する。基準から外れた場合は書き込み前に止めて報告する（`/patch` は再承認、`/task` は再承認なしで停止して報告、#517）。観測結果とその根拠は非公開の承認・引き継ぎに限る。

根拠: `components/commands/work.md:118-136`

## 統合ポイント

親がユーザーへの承認・回答待ち、子エージェント待ちで応答を終えるときは、Slack 通知用の状態を応答末尾に記載する。必要な cleanup を含めて成功した時点で完了の状態行を記載する。

- 単一 implementation: `components/commands/task.md`
- docs 不要の単一 patch: `components/commands/patch.md`
- 複数 issue orchestration: `components/commands/task-manager.md`
- agenda: `components/commands/mtg.md`
- workspace filter: installed `components/scripts/worktree-status.sh`

## 注意事項・既知の制限

- 1 invocation は最大3 issue。queue、自動 issue 選定、multi-issue patch は持たない。
- preflight は best-effort な existing-work detection であり distributed lock ではない。
- 完了済み merge は cleanup failure 時にも rollback しない。

## 変更履歴（git log より自動生成）

- b7ba81a feat(#550): limit the session-approved marker to the Phase 1 guard with release and amend
- 0f71da3 docs(#517): narrow deviation rule and Step 2 plan scope to Phase 1 (#523)
- 7a3ca7d feat(#519): allow /work batches with blocked-by resolved within input order (#520)
- e5ce646 feat(#505): report workflow state in Slack notifications (#506)
- 1883482 feat(#486): retire the hazard-scan analysis and hazard triage command (#500)
- 6ff841c feat(#484): remove the work-run observability feature (#496)
- 3891009 feat(#477): approve GitHub and push scope with work plans (#478)
- 2bf99da feat(#471): let AI agents auto-append to mistake and workflow-stop logs (#472)
- 1e3a4cc feat(#445): parent agent reviews and merges Ready PRs; remove git-pr-merge, review-resolve, codex-review (#446)
- 6085a27 refactor(#422): separate project and global installation (#423)
## ミス・停止ログへの自動追記（共有契約）

AI が `/work` の実行中に、ミスと想定外の停止を各 repository の `docs/L2_development/log_ai_mistakes.md`・`log_workflow_stops.md` へ自動で追記するための共有契約を定義する（issue #471）。ログは後で分析し、ミスと不要な停止を減らす skill 改善に使うことが目的で、人間は読むだけで書かない。

- 承認: `/task`・`/patch` の plan の固定の最終項目として開示し、plan 承認が追記の承認を兼ねる。追記先 2 ファイルは作業リポジトリ内であり、session-approved には含めない（session-approved は Phase 1 Step 3 のガードだけ。#550）。
- 書き込み場所: 作業ブランチ上で追記し、通常の commit に含める。PR 作成後の merge 前は head を変えない（`--match-head-commit` と reviewed head を保つため）。
- 記録しない場面: 作業ブランチが無い場面（Phase 0 の停止、plan 承認前、`main` 上、merge 済みの後）は、ファイルに追記せず最終報告に事実を明記して追記用の `/work` 実行を提案する。mutation 前に何も変更しない Phase 0 の不変条件を損なわないため。
- best-effort: 追記の失敗は gate・routing・approval・merge・停止判断を変えない。fail-open の方針。
- 他の command は契約を参照するだけで、再記述しない。

根拠: `components/commands/work.md:42-53`
