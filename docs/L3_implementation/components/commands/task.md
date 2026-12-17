# `components/commands/task.md`

## 目的・役割

docs 変更を伴う issue-specific implementation workflow。通常の単一 issue と `/task-manager` 配下の delegated worker が同一の調査・plan・実装・validation・documentation・Ready PR contract を共有する。

根拠: `components/commands/task.md:1-44`, `components/commands/task.md:262-298`（Phase 3）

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
- delegated mode は `task.md`・`coding-*.md` を payload の絶対パス（`Command root`）から読み、ファイルシステム探索をしない。
- plan approval 前に file edit を行わず、承認範囲ブロック（Phase 1 の `file:` と必須 `tool:` のみ）と session-approved を書き、`verify-session-approved.sh` で検証する（issue #516。#550 で issue 番号と Phase 2 以降の固定 entry を廃止）。OK なら検証マーカーが書かれる。Phase 2 の開始時（Step 0）に `release` でマーカーだけを外す。Phase 1 の範囲変更はユーザー再承認後に `amend` を使う。NG は最大3回まで再生成して再実行し、3回 NG・承認範囲ブロック不正・リポジトリ外パスが必要な場合は STOP して報告し、plan 変更は Step 2 から再承認する。
- delegated worker は `/task-manager` 経由で issue-specific plan approval を受け、同じ worker が Ready PR まで継続し、以降のレビュー・merge は親が行う。
- 通常モードも delegated mode も、plan 承認後に worker が作業ブランチを作る。通常モードは approved plan の slug、delegated mode は payload の `Base SHA`（共有 working tree の現在 HEAD、latest `origin/main`）を根にする。別 worktree は作らず、branch の付け替えもしない。
- reusable evidence は `validated_head_sha`、`validated_base_sha`（latest `origin/main`）、exact `full` scope、exact validation plan、`success` outcome をすべて持つ場合だけ生成する。head/base drift、失敗、targeted-only result は evidence に昇格しない。

根拠: `components/commands/task.md:43-57`, `components/commands/task.md:132-159`, `components/commands/task.md:232-245`

調査・プランには、対象 repository が定めた docs 配置とディレクトリ内 README の扱いを含める。README.md・索引・一覧などの docs 更新は Phase 2 Step 2 の `/docs-sync` の責務であり、プランの変更対象に含めない。プランに含める docs は変更対象ファイルに対応する L3 per-file doc だけである（#548）。 根拠: `components/commands/task.md:90-91`, `components/commands/task.md:107`。

## 重要な設計判断

- ordinary/delegated task の実装契約を一つにし、task-manager が function/test/doc plan を再定義する二重構造をなくす。
- project-wide context は `/work`、issue-specific judgment は `/task`、直列実装順/batch 管理は `/task-manager`、単発の PR レビュー・判定検証・CI/merge 前検証・squash merge・ローカル `main` 同期・`close-issue` 呼び出しの正本は `commands/review-merge.md` に分離する（issue #573）。`task.md` Phase 3 は親エージェントによる `commands/review-merge.md` 呼び出しと、`changes_requested` / 修正可能な `ci_failed` 時の修正・`check-delivery-snapshot.sh` 検証・既存 PR ブランチへの push・最大3回のリトライループのみを所有する。サブエージェントを起動できない delegated worker は handoff で待機するだけとし、修正は同じ PR ブランチへの push のみで PR は作り直さない。
- PR は ordinary path と同じ Ready 状態まで作り、worker 固有の Draft-only result を導入しない。
- delegated worker は `#(k-1)` が squash 済みの latest `origin/main` から分岐して実装する（#412 の approved-head chain を撤回、issue #414）。base が本物の latest `origin/main` なので、full-suite を issue につき1回だけ結合状態に対して回せば足り、親エージェントは厳密な head/base SHA 一致でのみ evidence を merge 前検証に再利用する。
- full-suite evidence は final Ready PR head の確定後にだけ生成し、pre-commit validation や後から docs commit が加わる途中 head を再利用可能として扱わない。

## GitHub・push の確認結果

GitHub・push の確認は Step 2 のプラン項目ではない（#517）。plan 承認後に `verify-session-approved.sh` が配送先スナップショットを固定し、`/git-pr` の push・PR 作成と Phase 3 の修正 push の直前に `check-delivery-snapshot.sh` が現在値と比較する。`OK` 以外は再承認を求めず停止して報告し、承認済みの操作先を issue 起票の委譲先・`/git-pr`・Phase 3 に引き継ぐ。再レビュー時の push にも初回と同じ承認範囲を適用する。

根拠: `components/commands/task.md:73`, `components/commands/task.md:120`, `components/commands/task.md:141-146`, `components/commands/task.md:237-238`, `components/commands/task.md:258-265`, `components/commands/task.md:313-316`

## 統合ポイント

親がユーザーに実装プランを提示するときは、`/work` の通知契約に従い承認待ちを明示する。delegated worker の Ready PR 引き渡しでは完了を宣言しない。

- caller: `components/commands/work.md`、`components/commands/task-manager.md`
- docs: `components/commands/docs-sync.md`
- publication: `components/commands/git-pr.md`
- commit: `components/commands/git-commit.md`
- review/merge: `components/commands/review-merge.md`（Phase 3 から `caller_mode: task` で呼び出す）
- session scope: installed `components/hooks/lib/session-paths.sh`

## 注意事項・既知の制限

- delegated mode でも plan の approval は issue ごとに必須で、`/task-manager` は他 worker の gate と束ねずに relay する。Ready PR の人間承認ゲートはサブエージェントレビューに置き換えられた。
- worker はレビュー起動、merge、ローカル main 取り込み、parent workspace cleanup、stash restoration を行わない。
- 親 chain と `close-issue`: merge 成功後の親 chain 解決と `commands/close-issue.md` 呼び出しは `commands/review-merge.md` が実行し、結果を `close_issue_result` として返す。Phase 3 はその結果を最終報告 G に含める。失敗・保留は merge 結果に影響しない。
- 単発レビューの判定検証・CI/merge 前検証・squash merge・ローカル `main` 同期の詳細は `commands/review-merge.md` が正本（`task.md` には複製しない）。`task.md` Phase 3 は `commands/review-merge.md` を最大3回（`rebuttals` による再評価ラウンドを含む）まで呼び出し、`changes_requested` の blocking 指摘を一次証拠に基づき `fix`（修正・`/git-commit`・`check-delivery-snapshot.sh` 検証・既存 PR ブランチへの push。レビュアー案の丸呑みは不要）/ `rebut`（一次証拠を `rebuttals` に添えて1回限りの再評価を依頼。観点 6 は反証不可。再評価後も未解消なら停止して人間へエスカレーション）/ `hold`（証拠不足または承認済み設計変更が必要。停止して人間へエスカレーション）に分類し、各指摘の1行 disposition ログを PR コメント（`gh pr comment`）に記録する。merge は承認済み完了条件の充足・CI 成功・未解消 blocking 指摘ゼロを満たす場合のみ行う。修正可能な `ci_failed` も修正・commit・push で再試行する。Phase 2 のガードが作る `task-phase2: auto stash` は `/work` の復元対象外で自動復元されないため、作成した場合は最終報告（項目 H）または delegated mode の handoff に stash 名と復元方法（`git stash pop`）を記載する。
- Phase 1（Step 3）の実装中の承認済みプランからの逸脱は事後報告ではなく停止・再承認（Step 3.0。Phase 2 以降には適用しない、#517）。ユーザーが対話で選んだ方法は「ユーザー決定事項」としてプランと issue コメントに記録し、PR 作成前に完了条件を達成/未達/代替で証拠つきに照合する。最終報告は逸脱・未達項目を A の前に置く。根拠: `components/commands/task.md` Step 2 / Step 3.0 / Step 3.2 / Phase 3 最終報告
- Step 2 は repo profile の `commands["test:ci"]` を共有検証の入口として優先する。未定義の場合は CI の検証コマンドを全件選び、CI 定義がなければ repo profile の test コマンドを使う。Step 3.2 は準備済みの環境で検証だけを PR 作成前に実行し、不足している依存関係で実行できない検証は未達／代替として扱う。根拠: `components/commands/task.md:108`, `components/commands/task.md:179`
- Phase 2 は Step 1（PR 本文・タイトルの準備）、Step 2（ドキュメントの更新 = `/docs-sync` の実行）、Step 3（PR の作成 = `/git-pr` の実行）に分かれる（#527）。Step 2 の `/docs-sync` は必ず実行し、HARD STOP と判定されると `/init-docs` documentation-only mode が必ず（AI 判断で省略・代替せず）広範囲の docs 更新を自動実行する（issue #498）。#517 以降は Step 2 の plan 注記ではなく Phase 2 の固定動作で、部分完了・失敗は「Phase 2 以降・リポジトリ外操作の異常時（停止して報告）」節に従う。この節は Phase 2/3 の異常とリポジトリ外操作（ワークスペース統括レベルの委譲を案内）を再承認なしの停止・報告として1箇所に集約する。Step 2 の plan は Phase 1 の内容（完了条件、ユーザー決定事項、Before/After、変更対象、検証、ロールバック、ファイル一覧、`tool:git_write`・`tool:gh_label_write`、タスクリスト）のみ。根拠: `components/commands/task.md` Step 2 / Phase 2 以降の異常時の節
- レビューが3回通らない場合は merge せず、理由を最終報告に含めて終了する。merge は `--match-head-commit` でレビュー済み head に固定し、conflict は自動解決しない。
- Step 2 は「プラン案策定」で、AI が提示するプランは案であり、ユーザー承認で初めて確定する（#529）。
- Phase 1 Step 3 は実装が責務で、更新してよいドキュメントは L3 per-file docs のみ。README.md・その他の aggregate docs は Step 3 で更新せず、Phase 2 Step 2 の `/docs-sync` が diff を事実として更新する（#529）。
- batch は入力順に1 issue ずつ完全直列で処理され、`#(k+1)` の worker は `#k` の merge 完了後に起動する。実装 wall time は直列（3 issue で概ね 3×）。
- 全 delegated worker が PR preparation で結合状態に対する authoritative full-suite を1回実行し、親エージェントは厳密な head/base SHA 一致でのみその evidence を merge 前検証に再利用する。

## ミス・停止ログへの自動追記

ログ追記は Step 2 の plan 項目ではない（#517）。追記先 2 ファイルは作業リポジトリ内で、session-approved には含めない（#550）。Step 3.0 と Phase 2・3 の停止・ミスは `components/commands/work.md` の共有契約に従って作業ブランチ上で追記する。最終報告には項目 I（追記した件数と、追記できなかった事象）を置く。契約本体は `work.md` が正本。

根拠: `components/commands/task.md:132`, `components/commands/task.md:175`

## 変更履歴（git log より自動生成）

- c6f70ad feat(#574): add evidence-based blocking finding dispositions and PR comment logging
- 4181dfb feat(#573): move review-and-merge source of truth to review-merge.md (#576)
- 38a7cdf fix(#570): share verification between CI and local task runs (#571)
- b0c3157 feat(#550): limit the session-approved marker to the Phase 1 guard with release and amend (#551)
- a8351aa fix(#548): separate Phase 1 approval scope from docs-sync and later phases (#549)
- 694d2e8 feat(#545): require full CI command run and index-file candidates in task.md (#546)
- 5c9799c chore(#529): rename task Step 2 to draft-plan and scope Step 3 docs to L3 per-file only (#530)
- 19eebc7 refactor(#527): split task Phase 2 into PR body, docs sync, and PR creation steps (#528)
- 0f71da3 docs(#517): narrow deviation rule and Step 2 plan scope to Phase 1 (#523)
- 9c41f93 feat(#516): add session-approved verifier with verification marker and hook check (#522)
