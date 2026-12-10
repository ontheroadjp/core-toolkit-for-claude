# `components/commands/task-manager.md`

## 目的・役割

`/work` が validation 済みの2〜3 issue を渡した場合だけ動作する internal batch orchestrator。delegated `/task` workers の lifecycle と independent approvals を管理する。worker は入力順に**完全直列**で1件ずつ処理し、investigation・planning・実装・レビュー・merge のすべてが直列で、同時に active な worker は常に1つである。

根拠: `components/commands/task-manager.md:1-33`

## 動作の概要

1. `/work` から accepted issue metadata、complete project context、base SHA、workspace/stash ownership を受け取る。
2. accepted issue を入力順に1件ずつ処理する。各 `#k` について、共有 working tree を latest `origin/main`（`#(k-1)` の squash commit を含む）へ fast-forward し（失敗したら `#k` を起動せず既存の停止契約に従い理由を返す）、その SHA を `Base SHA` として real `task-worker` sub-agent 1つに渡し、解決済み絶対パス（`Command root`・`Work-run events helper`・`L3 doc root`）とともに `<Command root>/task.md` delegated mode を実行させる。
3. plan を到着順に issue 単独で承認へ relay し、複数 issue の gate を束ねて提示せず、1 プロンプト＝1 issue の問いにする。plan 承認で即実装。Ready PR handoff にユーザー承認ゲートはない。worker が Phase 2 の `task-phase2: auto stash` を報告した場合は、保持して `/work` への最終報告に含める。
4. Ready PR handoff 後は親として `task.md` Phase 3 を実行する: 毎回新規のレビュー用サブエージェント（最大3回、セキュリティ観点含む）→ `changes_requested` なら同じ worker を resume して同じ PR へ push → approve なら `--match-head-commit` で squash merge しローカル main を取り込む。3回通らなければ merge せず停止し理由を返す。判定は `criteria` 6行必須、無効判定の再試行は連続2回まで、CI check が存在すれば全 success でなければ merge しない（ローカルテスト代替は CI 不在時のみ）。Phase 3 は stash せず作業ツリー状態を決めない（dirty を理由に停止しない）。main 取り込み失敗は想定外のため停止せず、「merge 済み・ローカル main 未同期」と実行コマンドを報告し、issue は `completed` のまま。batch は継続し、次 issue 起動前の fast-forward が失敗した時点で既存の停止契約に従う。CI の pending 待機は上限つき、check 0件でもワークフローがあれば再確認する。`#k` は `#(k-1)` を含む latest `origin/main` から分岐しているため、latest-main refresh は通常 no-op か clean fast-forward になる。
5. `#k` が `completed` になってから `#(k+1)` の worker を起動する。
6. completion/failure、head、PR、validation、remaining worktree を `/work` へ返す。
7. worker が返した SHA-bound full-suite evidence（全 worker が issue につき1回返す。base は latest `origin/main`）は完全性と Ready PR head の一致だけを確認して保持し、merge 前検証では head/base の SHA が完全一致する場合にだけ再利用する。

根拠: `components/commands/task-manager.md:1-155`

## 主要な判定ロジック

- payload が不完全なら mutation せず failure を返す。
- issue state は `investigating`、`awaiting_plan_approval`、`implementing`、`awaiting_pr_approval`（レビュー・merge 待ち）、`completed`、`failed`。同時に active な worker は1つだけで、`#(k+1)` は `#k` が `origin/main` に squash merge されて `completed` になるまで起動しない。
- `MAX_TASK_WORKERS = 1`（同時実行数）。1 batch の issue 数は2〜3。worker model override なし。
- worker payload は `task.md`・`coding-*.md`・`work-run-events.sh` の解決済み絶対パスを運ぶ。worker は cwd 相対解決やファイルシステム探索をせず payload パスから読む（worker cwd はターゲットレポの working tree で、toolkit レポの `components/commands/` は相対解決できないため）。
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
- レビューと merge は親エージェントだけが行う（worker はサブエージェントを起動できない前提）。手順の正本は `task.md` Phase 3 で、task-manager は複製しない。

## GitHub・push の確認結果

承認対象の GitHub・push 範囲を含むプランを issue ごとに提示する。worker または親の書き込み範囲に変更がある場合も、同じ issue の承認ゲートを使う。

根拠: `components/commands/task-manager.md:115-123`

## 統合ポイント

- caller/session owner: `components/commands/work.md`
- worker contract: `components/commands/task.md`
- review/merge: `components/commands/task.md` Phase 3
- full-suite evidence producer: 全 delegated `components/commands/task.md` worker（issue につき1回、latest `origin/main` 上で）
- adapter: `components/skills/task-manager/SKILL.md`

## 注意事項・既知の制限

- standalone invocation は required handoff がないため `/work #x #y` を案内して終了する。
- 完全直列のため、3 issue バッチの wall time は概ね 1 issue の 3 倍。並行による短縮はしない。
- cross-session resume、distributed lock、persistent batch state、final batch docs PR は持たない。

- レビュアー入力に評価誘導の注記を加えない。worker の handoff にある承認済みプランからの逸脱・未達は `/work` への報告の先頭に事実のまま含め、逸脱が必要になった worker は停止して対象 issue の再承認を得る（`task.md` Step 3.0）。

## 変更履歴（git log より自動生成）

- 57f6c25 feat(#491): add close-issue command that closes issues and parent chains
- 3891009 feat(#477): approve GitHub and push scope with work plans (#478)
- 2bf99da feat(#471): let AI agents auto-append to mistake and workflow-stop logs (#472)
- 49912d0 feat(#463): prevent silent deviation from the approved plan in /task (#464)
- 89f702f docs(#455): report Phase 2 auto stash in final report and Ready PR handoff (#456)
- e13d654 docs: task-manager の取り込み失敗と fast-forward 失敗の停止契約の関係を明文化 (#453) (#454)
- 1cde7c0 feat(#451): remove stash handling from /review-merge and task.md Phase 3 (#452)
- 1e3a4cc feat(#445): parent agent reviews and merges Ready PRs; remove git-pr-merge, review-resolve, codex-review (#446)
- d221652 fix(#441): remove pre-PR implementation approval (#442)
- 6085a27 refactor(#422): separate project and global installation (#423)

## Work-run observability

共有契約は `components/commands/work.md`「Work-run observability › 共有契約」を参照し再記述しない。親 `/work` から `work_run_id` を受け取りworkerへ伝播し、`worker_registered`・issue state・plan/PR approval wait・`approved_head_recorded` を、それぞれの既存state transitionのownerがemitする。telemetry用の別state machineは持たない。

根拠: `components/commands/task-manager.md`（worker lifecycle, approval relay）

## ミス・停止ログへの自動追記

各 worker は自分の plan で承認された追記を自分の作業ブランチ上で行う。`/task-manager` 自身は `main` 上で検知した事象をファイルに追記せず、`/work` への最終報告に事実のまま含める（作業ブランチが無い場面の扱い）。レビューが通らず停止した issue は、同じ worker が PR ブランチへ追記・commit・push してよい（merge しないため reviewed head を損なわない）。契約本体は `components/commands/work.md` の共有契約が正本。

根拠: `components/commands/task-manager.md:33`
