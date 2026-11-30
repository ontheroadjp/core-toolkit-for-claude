# components/hooks/lib/README.md — L3 per-file doc

## 目的・役割

`components/hooks/lib/` ディレクトリの役割と `session-id.sh`・`session-paths.sh`・`approval-safety.sh` の使い方を開発者向けに説明するドキュメント。

## 動作の概要

- ファイル一覧表（`approval-safety.sh`・`session-id.sh`・`session-paths.sh`）
- `approval-safety.sh` が提供する `approval_safety_destructive_reason` 関数のシグネチャと検出対象を表で示す
- `session-id.sh` の `session_id_resolve` の使い方、および `components/commands/*.md` が `source` せず `session-paths.sh` 経由で使う理由（issue #316）
- `session-paths.sh` のモード（`session-approved`/`session-tmp-dir`）と `components/commands/*.md` からの呼び出し例をコードスニペットで説明

## 重要な設計判断

- 破壊的操作の判定リストは `components/hooks/lib/approval-safety.sh` が正となり、README はその一覧を人間可読な形で転記する
- README が `approval-safety.sh`/`session-id.sh`/`session-paths.sh` の仕様と乖離しないよう、これらを変更した際は本ファイルも更新すること
- `session-paths.sh` を追加した理由（`components/commands/*.md` のインライン展開が worktree 隔離セッションで harness に拒否される問題）は `docs/L3_implementation/components/hooks/lib/session-paths.sh.md` に詳細を記録し、本 README は要約のみを持つ

## 統合ポイント

- 参照元: `components/hooks/auto-approve-readonly.sh`、`components/hooks/guard-destructive-cmd.sh`、`components/hooks/cleanup-session.sh`（実際に source する）、`components/hooks/lib/session-paths.sh`（`session-id.sh` を source する）
- 参照元（直接実行）: `components/commands/task.md`・`patch.md`・`review-resolve.md`・`docs-sync.md`・`git-pr.md`・`triage-issues-for-hazard.md`（`session-paths.sh` を `bash` で直接実行）
- 関連: `docs/L3_implementation/components/hooks/auto_approve_readonly.md`、`docs/L3_implementation/components/hooks/lib/session-id.sh.md`、`docs/L3_implementation/components/hooks/lib/session-paths.sh.md`

根拠: `components/hooks/lib/README.md:1-55`, `components/hooks/lib/approval-safety.sh:1-87`

## 変更履歴（git log より自動生成）

- c3d9528 feat(#321): remove legacy hazard workflow remnants
- e7d5698 fix(#316): resolve session paths via components/hooks/lib/session-paths.sh to survive worktree-isolated harness guard
- db6d6c3 fix(#210): resolve session id from env instead of a shared pointer file
- 3656e6e docs(#175): add README.md to each module directory
