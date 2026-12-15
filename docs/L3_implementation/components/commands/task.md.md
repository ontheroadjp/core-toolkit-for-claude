# `components/commands/task.md`

## 目的・役割

`/work` から委譲される、docs 変更を伴う実装・issue・PR 作成フローを定義する。

根拠: `components/commands/task.md:1-248`

## 動作の概要

Phase 1 で調査、プラン承認、issue 作成、実装、テスト、L3 doc 更新、commit を行う。実装レビュー待ちを挟まず Phase 2 で PR 本文を準備し、追加変更の有無をユーザーに確認することなく `/docs-sync` と `/git-pr` へ委譲する。Phase 2 の clean workspace guard は `worktree-status.sh` を利用し、隔離 worktree の自己作成 symlink を自動除外して実際の差分だけを判定する。

根拠: `components/commands/task.md:69-248`

## 重要な設計判断

ローカル検証は repo profile の `commands["test:ci"]` を優先し、準備済みの環境で CI と共有するテスト・lint・ビルド確認を実行する。

G-2 と Phase 2 の self-created symlink 判定を同じヘルパーに委譲する。前者と後者で manifest 照合の実装・解釈が分岐しないようにするため。

プラン承認と session-approved・承認範囲ブロックは Phase 1 の実装範囲だけを表す（#548）。README.md・索引・一覧などの docs 更新は Phase 2 Step 2 の `/docs-sync` の責務で、プランの変更対象に含めない。プランに含める docs は、変更ファイルに対応する L3 per-file doc だけである。マーカー検証後の session-approved は write-once で、書き直して再検証する手順はない。Phase 1 の実装中に範囲を逸脱する場合は Step 3.0 に従って停止し、ユーザーの再承認を得る。Phase 2 以降は session-approved の拡張を必要としない（作業リポジトリ内の Edit・Write は hook が自動承認する）。#550 で、session-approved とマーカーは Phase 1 Step 3 のガードだけと定めた: verifier は Phase 2 以降の固定 entry を追加せず、Phase 2 の開始時に `release` でマーカーだけを外し（配送先スナップショットは残る）、Phase 1 の範囲変更はユーザー再承認後に `amend` で承認範囲ブロックから session-approved を作り直して再検証する。

## 統合ポイント

- 呼び出し元: `components/commands/work.md`
- 呼び出すもの: `components/commands/new-issue.md`、`components/commands/docs-sync.md`、`components/commands/git-pr.md`
- status helper: agent 別 `components/scripts/worktree-status.sh`

## 注意事項・既知の制限

helper が manifest を解決できない場合、workspace status は未フィルタの porcelain 出力として扱う。

## 変更履歴（git log より自動生成）

- b7ba81a feat(#550): limit the session-approved marker to the Phase 1 guard with release and amend
- a8351aa fix(#548): separate Phase 1 approval scope from docs-sync and later phases (#549)
- 694d2e8 feat(#545): require full CI command run and index-file candidates in task.md (#546)
- 5c9799c chore(#529): rename task Step 2 to draft-plan and scope Step 3 docs to L3 per-file only (#530)
- 19eebc7 refactor(#527): split task Phase 2 into PR body, docs sync, and PR creation steps (#528)
- 0f71da3 docs(#517): narrow deviation rule and Step 2 plan scope to Phase 1 (#523)
- 9c41f93 feat(#516): add session-approved verifier with verification marker and hook check (#522)
- b5bacb2 feat(#515): separate session-approved and session tmp dir per repository (#521)
- 390bb31 feat(#510): check parent Done Criteria before closing it in close-issue (#511)
- e5ce646 feat(#505): report workflow state in Slack notifications (#506)
