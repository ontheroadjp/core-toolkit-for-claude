# `components/commands/task-manager.md`

## 目的・役割

`/work` が validation 済みの2〜3 issue を渡した場合だけ動作する internal batch orchestrator。delegated `/task` workers の lifecycle と independent approvals を管理する。worker は入力順に**完全直列**で1件ずつ処理し、investigation・planning・実装・レビュー・merge のすべてが直列で、同時に active な worker は常に1つである。

根拠: `components/commands/task-manager.md:1-33`

## 動作の概要

1. `/work` から accepted issue metadata、complete project context、base SHA、workspace/stash ownership を受け取る。
2. accepted issue を入力順に1件ずつ処理する。各 `#k` について、共有 working tree を latest `origin/main`（`#(k-1)` の squash commit を含む）へ fast-forward し（失敗したら `#k` を起動せず既存の停止契約に従い理由を返す）、`#k` の native `blockedBy` の全 blocker が `CLOSED` であることを再確認し（open が残れば `#k` 以降を起動せず blocker と理由を `/work` へ返す。先行 issue が `completed` にならなかった場合も依存する後続は起動しない）、その SHA を `Base SHA` として real `task-worker` sub-agent 1つに渡し、解決済み絶対パス（`Command root`・`L3 doc root`）とともに `<Command root>/task.md` delegated mode を実行させる。
3. plan を到着順に issue 単独で承認へ relay し、複数 issue の gate を束ねて提示せず、1 プロンプト＝1 issue の問いにする。plan 承認で即実装。Ready PR handoff にユーザー承認ゲートはない。worker が Phase 2 の `task-phase2: auto stash` を報告した場合は、保持して `/work` への最終報告に含める。
4. Ready PR handoff 後は親として `commands/review-merge.md`（`caller_mode: task-manager`）を呼び出す最大3回（`rebuttals` による再評価ラウンドを含む）のループを実行する: `status: changes_requested`（1〜2回目）の blocking 指摘は一次証拠に基づき `fix`（同じ worker を resume して修正・`/git-commit`・`check-delivery-snapshot.sh` 検証・同じ PR へ push）/ `rebut`（一次証拠を `rebuttals` に添えて1回限りの再評価を依頼。観点 6 は反証不可。再評価後も未解消なら停止して人間へエスカレーション）/ `hold`（停止して人間へエスカレーション）に分類し、各指摘の1行 disposition ログを PR コメント（`gh pr comment`）に記録する。修正可能な `status: ci_failed`（1〜2回目）も同じ worker を resume して修正・push させる。`status: merged`（承認済み完了条件の充足・CI 成功・未解消 blocking 指摘ゼロ）なら `completed` へ遷移させ、3回通らない・`status: stopped`・`hold`・未解消の反証対立なら merge せず `failed` として batch を停止し理由を `/work` へ返す。単発のレビュー観点・判定フォーマット・CI 検証・squash merge・ローカル `main` 同期・`close-issue` 呼び出しの正本は `commands/review-merge.md` であり、ここでは複製しない。main 取り込み失敗は想定外のため停止せず、`completed` のまま報告し、次 issue 起動前の fast-forward が失敗した時点で既存の停止契約に従う。`#k` は `#(k-1)` を含む latest `origin/main` から分岐しているため、latest-main refresh は通常 no-op か clean fast-forward になる。
5. `#k` が `completed` になってから `#(k+1)` の worker を起動する。
6. completion/failure、head、PR、validation、remaining worktree を `/work` へ返す。
7. worker が返した SHA-bound full-suite evidence（全 worker が issue につき1回返す。base は latest `origin/main`）は完全性と Ready PR head の一致だけを確認して保持し、merge 前検証では head/base の SHA が完全一致する場合にだけ再利用する。

根拠: `components/commands/task-manager.md:1-155`

## 主要な判定ロジック

- payload が不完全なら mutation せず failure を返す。
- issue state は `investigating`、`awaiting_plan_approval`、`implementing`、`awaiting_pr_approval`（レビュー・merge 待ち）、`completed`、`failed`。同時に active な worker は1つだけで、`#(k+1)` は `#k` が `origin/main` に squash merge されて `completed` になるまで起動しない。
- `MAX_TASK_WORKERS = 1`（同時実行数）。1 batch の issue 数は2〜3。worker model override なし。
- worker payload は `task.md`・`coding-*.md` の解決済み絶対パスを運ぶ。worker は cwd 相対解決やファイルシステム探索をせず payload パスから読む（worker cwd はターゲットレポの working tree で、toolkit レポの `components/commands/` は相対解決できないため）。
- **per-issue worktree を作らない。** 同時に実装する issue が1件のため、delegated worker は ordinary `/task` と同じく共有 working tree 上で作業ブランチ `feat/<issue-number>-<slug>` を作成する。branch は worker が plan 承認後に作り、task-manager は事前作成しない。branch の付け替え（`reset` 等 rewriting）もしない。
- approval relay は非バッチ（必須）。ready handoff を他 issue と揃える目的で保留せず、複数 issue の plan gate を1プロンプトに束ねず、1 issue ずつ承認・却下・修正指示を受ける。
- cross-issue の待ちは1つだけ: `#(k+1)` の worker 起動 = `#k` の merge 完了。それ以外の gate は対象 issue の handoff 到着だけで進む。
- worker message 待機中は状態遷移のない進捗ナレーションを新ターンとして出さず、単一の長い wait で実 message / 必須 gate 到来時のみ発話する。
- レビュー・merge は先行 issue が completed のときだけ進む（batch は1 issue ずつ進むため in-flight PR は常に1本）。
- validation evidence の生成・補完・再利用判定は行わない。evidence がなくてもレビューと merge は継続する。

根拠: `components/commands/task-manager.md:23-46`, `components/commands/task-manager.md:97-133`

## 重要な設計判断

- `/work` 相当の preflight/project investigation と `/task` 相当の実装・docs・PR contract を削除し、reasoning と workflow definition の重複を避ける。
- #412 の「approved-head chain」（`#k` が `#(k-1)` の squash 前 approved PR head を `git merge` で内包）を撤回し、`#k` を `#(k-1)` が squash 済みの latest `origin/main` から分岐させる完全直列モデルへ移行した。実測バッチで、squash commit と approved head が git から分岐履歴として見えるため delivery のたびに merge conflict が発生し、削除したはずの conflict-repair 経路に依存していた（issue #414）。fresh base では分岐履歴そのものが存在しないため conflict は外部変更時のみになる。
- 同時に実装する issue が1件だけなので per-issue worktree は不要。delegated worker は ordinary `/task` と同じく共有 working tree でブランチを切り替える。worktree 作成・untracked/venv symlink 注入・`.claude/worktrees/` 管理が消える。並行セッションは従来どおり `/work-multi` が全体を1 worktree に包む。
- full-suite evidence は全 worker が凍結された base（latest `origin/main`）上で結合状態を issue につき1回検証する。親（task-manager）は厳密な head/base SHA 一致を満たす場合にだけ merge 前検証に再利用する。
- worker は既存 `/task` の delegated mode を完全に実行し、Draft-only な独自 pipeline を持たず Ready PR を返す。
- parent workspace と stash は session owner `/work` に残し、orchestrator は cleanup candidate の報告だけを行う。
- レビューと merge は親エージェントだけが行う（worker はサブエージェントを起動できない前提）。単発のレビュー・merge 手順の正本は `commands/review-merge.md` であり、task-manager は最大3回のリトライループと修正時の worker 再開のみを所有し、手順を複製しない（issue #573）。

## GitHub・push の確認結果

Phase 1 の内容と承認範囲ブロックだけのプランを issue ごとに提示する。GitHub・push の確認結果は plan 項目ではなく実行直前確認の契約で、worker または親の書き込みが承認範囲から外れる場合は書き込み前に停止して報告する（#517）。

根拠: `components/commands/task-manager.md:115-123`

## 統合ポイント

親がユーザーへの承認提示や委譲結果を待つときは、`/work` の通知契約に従い状態を記載する。batch の完了通知は cleanup 後に `/work` の親が記載する。

- caller/session owner: `components/commands/work.md`
- worker contract: `components/commands/task.md`
- review/merge: `components/commands/review-merge.md`（`caller_mode: task-manager`）
- full-suite evidence producer: 全 delegated `components/commands/task.md` worker（issue につき1回、latest `origin/main` 上で）
- adapter: `components/skills/task-manager/SKILL.md`

## 注意事項・既知の制限

- standalone invocation は required handoff がないため `/work #x #y` を案内して終了する。
- 完全直列のため、3 issue バッチの wall time は概ね 1 issue の 3 倍。並行による短縮はしない。
- cross-session resume、distributed lock、persistent batch state、final batch docs PR は持たない。

- レビュアー入力に評価誘導の注記を加えない。worker の handoff にある承認済みプランからの逸脱・未達は `/work` への報告の先頭に事実のまま含め、Phase 1 の実装中に逸脱が必要になった worker は停止して対象 issue の再承認を得る（`task.md` Step 3.0）。Phase 2 以降の異常は再承認を求めず停止して報告する。

## 変更履歴（git log より自動生成）

- c6f70ad feat(#574): add evidence-based blocking finding dispositions and PR comment logging
- 4181dfb feat(#573): move review-and-merge source of truth to review-merge.md (#576)
- 0f71da3 docs(#517): narrow deviation rule and Step 2 plan scope to Phase 1 (#523)
- 7a3ca7d feat(#519): allow /work batches with blocked-by resolved within input order (#520)
- e5ce646 feat(#505): report workflow state in Slack notifications (#506)
- 6ff841c feat(#484): remove the work-run observability feature (#496)
- dca08bd feat(#491): add close-issue command that closes issues and parent chains (#494)
- 3891009 feat(#477): approve GitHub and push scope with work plans (#478)
- 2bf99da feat(#471): let AI agents auto-append to mistake and workflow-stop logs (#472)
- 49912d0 feat(#463): prevent silent deviation from the approved plan in /task (#464)

## ミス・停止ログへの自動追記

各 worker は自分の plan で承認された追記を自分の作業ブランチ上で行う。`/task-manager` 自身は `main` 上で検知した事象をファイルに追記せず、`/work` への最終報告に事実のまま含める（作業ブランチが無い場面の扱い）。レビューが通らず停止した issue は、同じ worker が PR ブランチへ追記・commit・push してよい（merge しないため reviewed head を損なわない）。契約本体は `components/commands/work.md` の共有契約が正本。

根拠: `components/commands/task-manager.md:33`
