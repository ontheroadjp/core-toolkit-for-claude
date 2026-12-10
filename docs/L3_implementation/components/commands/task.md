# `components/commands/task.md`

## 目的・役割

docs 変更を伴う issue-specific implementation workflow。通常の単一 issue と `/task-manager` 配下の delegated worker が同一の調査・plan・実装・validation・documentation・Ready PR contract を共有する。

根拠: `components/commands/task.md:1-44`, `components/commands/task.md:241-306`（Phase 3）

## 動作の概要

- 通常モードは `/work` から単一作業として呼ばれ、ユーザー gate を直接扱う。
- delegated worker mode は `/work` の complete project context と `Base SHA`（起動時点の latest `origin/main`）を受け取り、issue-specific な不足だけを shortest-path で補完する。作業ブランチは事前作成されず、plan 承認後に worker 自身が共有 working tree の現在 HEAD（= `Base SHA`）から `feat/<issue-number>-<slug>` を作る。別 worktree は作らない。
- いずれも plan approval 後に実装・tests・L3 per-file docs・`/docs-sync`・`/git-pr` を順に実行し、Ready PR を作る。
- delegated mode は Ready PR handoff を `/task-manager` へ返し、レビュー・merge・ローカル main 取り込み・parent cleanup・stash restoration を行わない。
- 通常モードは Ready PR 作成後、トップレベル agent が Phase 3（親エージェントによるレビュー・merge）を実行する。
- 通常モードでもサブエージェントを起動できない場合、またはそれ自身がサブエージェントとして起動された場合は Phase 3 を実行せず Ready PR handoff（PR URL、head SHA、issue、検証結果）を返して終了する。レビュー・merge は起動可能な親が `/review-merge` で行う（issue #449）。command は実行環境固有のツール名を使わず「サブエージェント」で記述する。
- delegated mode の全 worker は、Ready PR の final remote head 確定後に approved full suite を issue につき1回実行し、成功時のみ SHA-bound validation evidence を handoff に含める。base は payload の `Base SHA`（latest `origin/main`。handoff 直前に依然 latest であることを確認する）。ordinary mode は evidence を生成しない。

根拠: `components/commands/task.md:43-57`, `components/commands/task.md:71-246`

## 主要な判定ロジック

- handed-off evidence の再読は `missing evidence`、`stale evidence`、`base drift` の path/range/reason を記録した場合だけ許可する。
- plan approval 前に file edit を行わず、session-approved へ tool/file/L3 scope を一度だけ書く。
- delegated worker は `/task-manager` 経由で issue-specific plan approval を受け、同じ worker が Ready PR まで継続し、以降のレビュー・merge は親が行う。
- 通常モードも delegated mode も、plan 承認後に worker が作業ブランチを作る。通常モードは approved plan の slug、delegated mode は payload の `Base SHA`（共有 working tree の現在 HEAD、latest `origin/main`）を根にする。別 worktree は作らず、branch の付け替えもしない。
- delegated mode は `task.md`・`coding-*.md`・`work-run-events.sh` を payload の絶対パス（`Command root`・`Work-run events helper`）から読み、ファイルシステム探索をしない。helper が `unavailable` なら event emit を省略する。
- reusable evidence は `validated_head_sha`、`validated_base_sha`（latest `origin/main`）、exact `full` scope、exact validation plan、`success` outcome をすべて持つ場合だけ生成する。head/base drift、失敗、targeted-only result は evidence に昇格しない。

根拠: `components/commands/task.md:43-57`, `components/commands/task.md:132-159`, `components/commands/task.md:232-245`

調査・プランには、対象 repository が定めた docs 配置とディレクトリ内 README の扱いを含める。 根拠: `components/commands/task.md:100`。

## 重要な設計判断

- ordinary/delegated task の実装契約を一つにし、task-manager が function/test/doc plan を再定義する二重構造をなくす。
- project-wide context は `/work`、issue-specific judgment は `/task`、直列実装順/レビュー・merge の順序は `/task-manager` に分離する。Ready PR 後のレビュー・merge・ローカル main 取り込みは親エージェント（通常モードはトップレベル agent、batch は `/task-manager`）が `### Phase 3` で行う。サブエージェントを起動できない delegated worker は handoff で待機するだけとし、レビューは毎回新規コンテキストのサブエージェント（最大3回、セキュリティ/個人情報・秘密情報の検出は常に blocking、判定は `approve | changes_requested`）が担い、修正は同じ PR ブランチへの push のみで PR は作り直さない。
- PR は ordinary path と同じ Ready 状態まで作り、worker 固有の Draft-only result を導入しない。
- delegated worker は `#(k-1)` が squash 済みの latest `origin/main` から分岐して実装する（#412 の approved-head chain を撤回、issue #414）。base が本物の latest `origin/main` なので、full-suite を issue につき1回だけ結合状態に対して回せば足り、親エージェントは厳密な head/base SHA 一致でのみ evidence を merge 前検証に再利用する。
- full-suite evidence は final Ready PR head の確定後にだけ生成し、pre-commit validation や後から docs commit が加わる途中 head を再利用可能として扱わない。

## GitHub・push の確認結果

通常・委譲モードのプランに、`/work` の観測結果と issue ごとの GitHub・push の予定操作を含める。書き込み担当が直前に再確認し、承認済みの操作先を issue 起票の委譲先・`/git-pr`・Phase 3 に引き継ぐ。再レビュー時の push にも初回と同じ承認範囲を適用する。

根拠: `components/commands/task.md:73`, `components/commands/task.md:120`, `components/commands/task.md:141-146`, `components/commands/task.md:237-238`, `components/commands/task.md:258-265`, `components/commands/task.md:313-316`

## 統合ポイント

- caller: `components/commands/work.md`、`components/commands/task-manager.md`
- docs: `components/commands/docs-sync.md`
- publication: `components/commands/git-pr.md`
- commit: `components/commands/git-commit.md`
- session scope: installed `components/hooks/lib/session-paths.sh`

## 注意事項・既知の制限

- delegated mode でも plan の approval は issue ごとに必須で、`/task-manager` は他 worker の gate と束ねずに relay する。Ready PR の人間承認ゲートはサブエージェントレビューに置き換えられた。
- worker はレビュー起動、merge、ローカル main 取り込み、parent workspace cleanup、stash restoration を行わない。
- 親 chain の事前承認（issue #491）: Step 2 の plan で対象 issue の親・祖先を read のみで解決して明記し、各番号を `tool:gh_issue_write:<親番号>` として列挙・session-approved に含める。Phase 3 の merge 成功後、親エージェント（batch は `/task-manager`）が `commands/close-issue.md` を実行し、結果を最終報告 G に含める。失敗は merge 結果に影響しない。
- 判定は6観点の `criteria` 必須で、欠落は形式不正（1回消費）。reviewed_head_sha 不一致の再試行は連続2回まで、3回目 approve 後の head ずれは停止。merge 前は CI check が存在すれば全 success 必須（failure・pending は merge しない。pending 待機は上限つき、check 0件でもワークフローがあれば再確認して0件なら停止。ローカルテスト代替は CI 不在時のみ）。Phase 3 は stash を作らない。Phase 2 のガードが作る `task-phase2: auto stash` は `/work` の復元対象外で自動復元されないため、作成した場合は最終報告（項目 H）または delegated mode の handoff に stash 名と復元方法（`git stash pop`）を記載する。
- 承認済みプランからの逸脱は事後報告ではなく停止・再承認（Step 3.0）。ユーザーが対話で選んだ方法は「ユーザー決定事項」としてプランと issue コメントに記録し、PR 作成前に完了条件を達成/未達/代替で証拠つきに照合する。親はレビュアー入力に評価誘導の注記を加えない。レビュー観点2は範囲超過に加え、方法の置換・未達も検出し（判定フォーマットは6行のまま）、PR 本文冒頭の `Deviations from the approved plan` と diff の整合も確認する。最終報告は逸脱・未達項目を A の前に置く。根拠: `components/commands/task.md` Step 2 / Step 3.0 / Step 3.2 / Phase 3 レビュー観点・最終報告
- Step 2 のプランには毎回「docs-sync HARD STOP 時の復旧」の注記を含める。Phase 2 の `/docs-sync` が HARD STOP と判定すると `/init-docs` documentation-only mode が広範囲の docs 更新を自動実行するため、プラン承認でこの工程を承認済み範囲に含め、Step 3.0 の逸脱（再承認要）として止まらないようにする。`/init-docs` が部分完了・失敗の場合は従来どおり停止して報告する。根拠: `components/commands/task.md` Step 2
- レビューが3回通らない場合は merge せず、理由を最終報告に含めて終了する。merge は `--match-head-commit` でレビュー済み head に固定し、conflict は自動解決しない。
- work-run events は新しい event/state を追加せず、`awaiting_pr_approval` をレビュー・merge 待ちに、`delivery_result outcome=success|failed|stopped` を merge 結果に再利用する。
- L3 per-file docs 以外の aggregate docs は `/docs-sync` が diff を事実として更新する。
- batch は入力順に1 issue ずつ完全直列で処理され、`#(k+1)` の worker は `#k` の merge 完了後に起動する。実装 wall time は直列（3 issue で概ね 3×）。
- 全 delegated worker が PR preparation で結合状態に対する authoritative full-suite を1回実行し、親エージェントは厳密な head/base SHA 一致でのみその evidence を merge 前検証に再利用する。

## 変更履歴（git log より自動生成）

- 57f6c25 feat(#491): add close-issue command that closes issues and parent chains
- 3891009 feat(#477): approve GitHub and push scope with work plans (#478)
- 2bf99da feat(#471): let AI agents auto-append to mistake and workflow-stop logs (#472)
- 1246a85 feat(#467): disclose docs-sync HARD STOP recovery in /task plan (#468)
- 49912d0 feat(#463): prevent silent deviation from the approved plan in /task (#464)
- 89f702f docs(#455): report Phase 2 auto stash in final report and Ready PR handoff (#456)
- 1cde7c0 feat(#451): remove stash handling from /review-merge and task.md Phase 3 (#452)
- 179997d feat(#449): add standalone /review-merge command and skill (#450)
- 1e3a4cc feat(#445): parent agent reviews and merges Ready PRs; remove git-pr-merge, review-resolve, codex-review (#446)
- 5dd8ef3 fix(#443): remove additional-changes prompt before docs-sync in /task (#444)

## Work-run observability

共有契約は `components/commands/work.md`「Work-run observability › 共有契約」を参照し再記述しない。`/task` は plan/Ready PR の issue-specific state（および Phase 3 の `delivery_result`） と approval wait だけを emit する。ordinary modeは親session context、delegated modeはworker attach済みcontext（helper パスは payload の `Work-run events helper`）を使う。

根拠: `components/commands/task.md`（Work-run event contract）

## ミス・停止ログへの自動追記

Step 2 の plan は、固定の最終項目として「ミスが起きたら `log_ai_mistakes.md` に、想定外の停止が起きたら `log_workflow_stops.md` に追記します」を毎回提示し、plan 承認がこの追記の承認を兼ねる。session-approved には追記先 2 ファイルの絶対パスを含める。Step 3.0 と Phase 2・3 の停止・ミスは `components/commands/work.md` の共有契約に従って作業ブランチ上で追記する。最終報告には項目 I（追記した件数と、追記できなかった事象）を置く。契約本体は `work.md` が正本。

根拠: `components/commands/task.md:132`, `components/commands/task.md:175`
