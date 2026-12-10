# `tests/commands/test-new-issue.sh`

## 目的・役割

`new-issue.md` の `blocked_by` 依存関係に関する仕様契約を検証する静的 shell test（issue #492）。

## 動作の概要

`components/commands/new-issue.md` に対し、技術的依存のみの宣言、単一承認への包含、Step 5 での `gh issue edit <blocked> --add-blocked-by <blocker>` による設定、親子・単体分割の両方が対象であること、失敗時に rollback せず失敗関係を報告すること、Step 6 での報告、本文・コメントへのフォールバック禁止を文字列で確認する。また設定の記述が sub-issue 紐付けより後・Step 6 より前に並ぶこと、新しい session-approved category（`tool:gh_dependency_write`）が導入されていないことを確認する。

根拠: `tests/commands/test-new-issue.sh:1-end`

## 重要な設計判断

承認範囲を広げない方針を契約として固定する。hook 側の対応は `tests/hooks/test-approval-hooks.sh` で、`gh issue edit <N> --add-blocked-by` が既存の `tool:gh_issue_write:<N>` スコープに従うこと、`gh api -X POST .../dependencies/blocked_by` が自動承認されないことを確認する。

## 統合ポイント

- 対象: `components/commands/new-issue.md`
- 実行: `bash tests/commands/test-new-issue.sh`（profile の `test:new-issue`）

## 注意事項・既知の制限

静的な文字列検証のみで、実 GitHub API は呼ばない。CI の `.github/workflows/test.yml` には登録されていない（他の command テストと同様）。
