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

- 4e3b2af fix(#443): remove additional-changes prompt before docs-sync in /task
- f9a5d08 fix(#441): remove pre-PR implementation approval
- 6085a27 refactor(#422): separate project and global installation (#423)
