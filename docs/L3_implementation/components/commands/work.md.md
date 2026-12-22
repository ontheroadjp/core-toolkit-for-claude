# `components/commands/work.md`

## 目的・役割

`/work` の共通入口として、workspace の安全な開始状態を確認し、親 issue であれば次に実行すべき子 issue を報告して終了し、それ以外を `/task` または `/patch` へルーティングする。`/work-multi` の worktree 内でも同じ仕様を実行する。

根拠: `components/commands/work.md:1-185`

## 動作の概要

Phase 0 の P-2 で、他の事前検証を通過した単一 issue に `agenda` label が完全一致で含まれる場合は `/mtg` に委譲する。複数 issue の入力に `agenda` が1件でもあれば、該当 issue を報告し、project-wide investigation や変更操作の前に invocation 全体を停止する。

根拠: `components/commands/work.md:56-86`

G-0 で通常 worktree と `EnterWorktree` 作成 worktree を区別して main checkout を安全に扱い、G-1 で agent 別に配布された `worktree-status.sh` を実行して workspace 状態を判定する。G-2 では `docs/.ai/repo.profile.json` と `primary_docs.investigation`（通常は `docs/L3_implementation/specification_summary.md` の絞り込み読み）を project-wide context の主起点とし、`README.md` は人間向け入口として両者で足りる場合は読み込みを必須としない（issue #581）。このヘルパーは通常実行では `git status --porcelain` と同じ結果を返し、隔離 worktree の current session manifest が存在するときだけ、linker が作成した symlink を除外する。issue 番号が指定された場合は、label 判定より先に native `subIssues` と未完了 task list から子 issue を収集し、open かつ native `blockedBy` が全て closed の最初の子 issue を報告して終了する。子 issue は自動実装しない。複数 issue の入力では、open な native `blockedBy` を入力順の位置と照合する。blocker が `CLOSED`、または入力内で blocked issue より前にあれば停止せず（`/task-manager` が直列で先に merge する）、集合外の open blocker・同位置以降の blocker（順序矛盾、循環を含む）は mutation 前に停止して issue ごとに理由を報告する。

根拠: `components/commands/work.md:88-145`

## 重要な設計判断

- self-created symlink の manifest 照合を workflow 文面の手作業にせず、共通ヘルパーへ集約する。G-2 と `/task` Phase 2 の判定差を防ぎ、繰り返しの推論を不要にするため。
- manifest がない場合は status を変更しない。`/work` 単体利用と、helper 未配布の既存環境を後方互換に保つため。

## 統合ポイント

- 呼び出し元: `/work`、`/work-multi` Step 1
- 呼び出すもの: agent 別 `components/scripts/worktree-status.sh`、`components/commands/task.md`、`components/commands/patch.md`
- 関連: `components/scripts/link-worktree-untracked.sh` が session manifest を生成する

## 注意事項・既知の制限

manifest に記録されない untracked path は、worktree 内でも実際の差分として扱う。

親 issue の子 issue 選択は native dependency を唯一の根拠とする。dependency の取得に失敗した場合や実装可能な子 issue がない場合は、推測せず状況を報告して終了する。

## 変更履歴（git log より自動生成）

- 4e8da64 fix(#556): clarify work agenda routing (WORK-02)
- b0c3157 feat(#550): limit the session-approved marker to the Phase 1 guard with release and amend (#551)
- 0f71da3 docs(#517): narrow deviation rule and Step 2 plan scope to Phase 1 (#523)
- 7a3ca7d feat(#519): allow /work batches with blocked-by resolved within input order (#520)
- e5ce646 feat(#505): report workflow state in Slack notifications (#506)
- 1883482 feat(#486): retire the hazard-scan analysis and hazard triage command (#500)
- 6ff841c feat(#484): remove the work-run observability feature (#496)
- 3891009 feat(#477): approve GitHub and push scope with work plans (#478)
- 2bf99da feat(#471): let AI agents auto-append to mistake and workflow-stop logs (#472)
- 1e3a4cc feat(#445): parent agent reviews and merges Ready PRs; remove git-pr-merge, review-resolve, codex-review (#446)
