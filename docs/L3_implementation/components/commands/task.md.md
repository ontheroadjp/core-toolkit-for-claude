# `components/commands/task.md`

## 目的・役割

`/work` から委譲される、docs 変更を伴う実装・issue・PR 作成フローを定義する。

根拠: `components/commands/task.md:1-248`

## 動作の概要

Phase 1 で調査、プラン承認、issue 作成、実装、テスト、L3 doc 更新、commit を行う。実装レビュー待ちを挟まず Phase 2 で PR 本文を準備し、追加変更の有無をユーザーに確認することなく `/docs-sync` と `/git-pr` へ委譲する。Phase 2 の clean workspace guard は `worktree-status.sh` を利用し、隔離 worktree の自己作成 symlink を自動除外して実際の差分だけを判定する。

根拠: `components/commands/task.md:69-248`

## 重要な設計判断

G-2 と Phase 2 の self-created symlink 判定を同じヘルパーに委譲する。前者と後者で manifest 照合の実装・解釈が分岐しないようにするため。

## 統合ポイント

- 呼び出し元: `components/commands/work.md`
- 呼び出すもの: `components/commands/new-issue.md`、`components/commands/docs-sync.md`、`components/commands/git-pr.md`
- status helper: agent 別 `components/scripts/worktree-status.sh`

## 注意事項・既知の制限

helper が manifest を解決できない場合、workspace status は未フィルタの porcelain 出力として扱う。

## 変更履歴（git log より自動生成）

- 94935f2 feat(#484): remove the work-run observability feature
- dca08bd feat(#491): add close-issue command that closes issues and parent chains (#494)
- 3891009 feat(#477): approve GitHub and push scope with work plans (#478)
- 2bf99da feat(#471): let AI agents auto-append to mistake and workflow-stop logs (#472)
- 1246a85 feat(#467): disclose docs-sync HARD STOP recovery in /task plan (#468)
- 49912d0 feat(#463): prevent silent deviation from the approved plan in /task (#464)
- 89f702f docs(#455): report Phase 2 auto stash in final report and Ready PR handoff (#456)
- 1cde7c0 feat(#451): remove stash handling from /review-merge and task.md Phase 3 (#452)
- 179997d feat(#449): add standalone /review-merge command and skill (#450)
- 1e3a4cc feat(#445): parent agent reviews and merges Ready PRs; remove git-pr-merge, review-resolve, codex-review (#446)
