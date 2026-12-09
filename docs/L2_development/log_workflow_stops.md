# ワークフロー停止記録

## 目的

ワークフローが最後まで完了せず途中で停止した場合に、停止した場所とその理由を記録する。ある程度溜まった時点で内容を分析し、不要な停止を減らす方向で skill / command / hook を改善するための一次データとして使う。

## 運用ルール

- 末尾に追記するだけにする。既存エントリは編集も削除もしない。例外として、改善後に `status` だけは更新してよい。
- ファイルを増やさない。このファイル 1 つに追記し続ける。
- 観測した事実だけを書く。憶測は書かない。
- 個人情報、秘密情報、ユーザー固有の絶対パス・ホームディレクトリ名は書かない。
- 書き込むのは AI だけで、人間は読むだけにする。AI は `/work` の実行中に、承認済みプランの最終項目に従って自動で追記する。追記の契約の正本は `commands/work.md` の「ミス・停止ログへの自動追記（共有契約）」。
- 雛形の「（まだありません…）」行は、最初の追記時に限り削除してよい。

## 記録対象

- 記録する: 想定外の停止、失敗による停止、不要だった確認・承認要求。
- 記録しない: 設計どおりの承認待ち（plan 承認、merge 承認など）、正常な完了。
- AI のミスそのものは `log_ai_mistakes.md` に記録する。停止の原因がミスだった場合は両方に記録し、互いの見出しを参照する。

## エントリ形式

1 エントリは 1 つの `###` 見出しとし、下のキーを固定の順序で書く。見出しは `YYYY-MM-DD-NN <一行要約>`（NN は同日内の連番）。

```text
### YYYY-MM-DD-NN <一行要約>
date:
workflow:         # work / task / task-manager / docs-sync / git-pr / review-merge など
stopped_at:       # command 仕様上の位置。例: task Phase 3 merge 前検証
issue_pr:         # 例: #123 / PR #124 / none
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

### 2026-12-09-01 session-approved の範囲拡張が hook にブロックされた
date: 2026-12-09
workflow: task
stopped_at: docs-sync Phase 2 後の session-approved 再書き込み
issue_pr: #471
stop_type: hook_block
stop_reason: Step 2 で提示していない新規エントリ（README.md と repository_structure.md）を session-approved に追加しようとして、hook が範囲拡張としてブロックした。根拠は task.md Step 2 の「実行中にスコープを追加しようとすると hook がブロックする」。
was_necessary: unclear
could_avoid_by: skill_change
avoidance_idea: プラン作成時に、docs-sync が更新しがちな索引系ファイル（README.md、repository_structure.md、module_guides 配下）を更新候補として含める。または、スコープ追加時に Step 2 へ戻る手順を task.md に明記する。
user_action: ユーザーは追加の更新を承認した。hook を通す手順は取らず、編集は別経路で適用した（log_ai_mistakes.md の同日 01 を参照）。
resumed: yes
status: open
