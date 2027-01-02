# ワークフロー停止記録

## 目的

ワークフローが最後まで完了せず途中で停止した場合に、停止した場所とその理由を記録する。ある程度溜まった時点で内容を分析し、不要な停止を減らす方向で skill / command / hook を改善するための一次データとして使う。

## 運用ルール

- 配置先はリポジトリルート直下の `logs/log_workflow_stops.md` とする（`docs/` 配下には置かない）。
- 末尾に追記するだけにする。既存エントリは編集も削除もしない。例外は、スクリプトによる2つの更新だけである。失敗を直す issue の実装者が、対策と同じ PR で行う `status` の更新と、`issue_pr` への番号の補完である。
- エントリは、発生した PR とは別の後続 PR に自動で合流することがある。発生元の作業は、差分の PR ではなく各エントリの `issue_pr:` で識別する。
- ファイルを増やさない。このファイル 1 つに追記し続ける。
- 観測した事実だけを書く。憶測は書かない。
- 個人情報、秘密情報、ユーザー固有の絶対パス・ホームディレクトリ名は書かない。
- 書き込むのは AI だけで、人間は読むだけにする。AI は `/work` の実行中に、常設規則に従って自動で追記する。追記の契約の正本は `commands/work.md` の「ミス・停止ログへの自動追記（共有契約）」。
- 追記は `pending-log.sh` で行い、このファイルへ直接は書かない。雛形の「（まだありません…）」行は、最初の追記時にスクリプトが削除する。

## 記録対象

- 記録する: 想定外の停止、失敗による停止、不要だった確認・承認要求。
- 記録しない: 設計どおりの承認待ち（plan 承認、merge 承認など）、正常な完了。
- AI のミスそのものは `logs/log_ai_mistakes.md` に記録する。停止の原因がミスだった場合は両方に記録し、互いの見出しを参照する。

## エントリ形式

1 エントリは 1 つの `###` 見出しとし、下のキーを固定の順序で書く。見出しは `YYYY-MM-DD-NN <一行要約>`（NN は保存時にスクリプトが付ける9桁の番号。以前のエントリでは同日内の連番）。

```text
### YYYY-MM-DD-NN <一行要約>
date:
workflow:         # work / task / task-manager / docs-sync / git-pr / review-merge など
stopped_at:       # command 仕様上の位置。例: task Phase 3 merge 前検証
issue_pr:         # 発生元。#123 / PR #124 | PR #124 | #123（PR 作成前） | none（issue もない）
stop_type:        # 下記の語彙から 1 つ
stop_reason:      # 停止条件と、その根拠になった仕様の箇所
was_necessary:    # yes（安全上必須） | no（回避可能だった） | unclear
could_avoid_by:   # skill_change | hook | doc | none | unknown
avoidance_idea:   # 停止せず進める、または自動回復する具体案。安全なデフォルトがあれば明記
user_action:      # ユーザーが次に取った行動
resumed:          # yes | no | partial
status:           # open | addressed(#issue) | wontfix
```

### stop_type の語彙

- `unnecessary_approval`: 不要だった承認・確認要求
- `preflight_gate`: preflight で停止
- `conflict`: branch / worktree / PR / merge の競合
- `review_limit_exceeded`: レビュー最大回数を超過
- `ci_failure_or_timeout`: CI の失敗または待機の上限超過
- `tool_or_permission_block`: ツールや権限の拒否
- `hook_block`: hook によるブロック
- `spec_ambiguity`: 仕様の曖昧さで判断不能
- `environment_error`: 環境要因のエラー
- `other`: 上記以外

## エントリ

（まだありません。停止が起きた時点で、以下に追記する）
