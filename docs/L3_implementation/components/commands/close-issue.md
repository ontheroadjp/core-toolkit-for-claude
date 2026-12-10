# /close-issue specification

## 目的・役割

`components/commands/close-issue.md` は、issue を close し、その親の native sub-issue が全て closed になった場合は親・祖先 chain も close する standalone command である（issue #491）。GitHub は子 issue を PR の `Closes #N` で close するが、native sub-issue の親は close しないため、`/review-merge` と `/task` Phase 3 の merge 後に決定論的に親を close する手順として分離した。`/work` のルーティングには組み込まない。

根拠: `components/commands/close-issue.md:1-10`

## 動作の概要

引数の issue 番号について、`gh api repos/:owner/:repo/issues/<N>[/parent|/sub_issues]`（GET のみ）で状態を取得し、判定スクリプト（command 内の `bash close-issue-plan` ブロック）が `CLOSE` / `ALREADY_CLOSED` / `HOLD` / `STOP` / `NOTE` 行を出力する。agent は `CLOSE` 行を出力順に `gh issue close` で実行し、close した issue（親を含む）、保留理由、not planned の close reason、未 close とその理由を報告する。

根拠: `components/commands/close-issue.md:22-92`

## 主要な判定ロジック

- 対象に open な sub-issue があれば何も close せず `STOP`（exit 2）。
- 対象が open なら `CLOSE`、closed なら `ALREADY_CLOSED`。その後 `/parent` を辿り、親の sub-issue のうち対象（chain 上の直前の issue）以外に open があれば `HOLD` で止まり、なければ親を `CLOSE`（既に closed なら `ALREADY_CLOSED`）して上位へ繰り返す。
- `state_reason` が `not_planned` の closed な sub-issue は closed と数え、`NOTE` で reason を報告する。
- 子で兄弟に open がある場合も、対象自身が open なら対象は close する（親には触れない）。

根拠: `components/commands/close-issue.md:36-82`

## 重要な設計判断

- 判定を LLM に任せず、スクリプトと API 状態で決める。テスト（`tests/commands/test-close-issue.sh`）は command 内のスクリプトを抽出して mock `gh` で実行するため、spec と検証対象が乖離しない。
- 親 close は呼び出し元（`/task`・`/review-merge`）の plan で事前承認される。plan 作成時に親 chain を read のみの API で解決し、各番号を `tool:gh_issue_write:<番号>` として session-approved に含める。既存 hook が番号一致で承認するため hook は変更せず、承認範囲は plan に明記した番号に限る。
- close-issue の失敗・未 close は merge 結果に影響させない。

根拠: `components/commands/close-issue.md:11-20`, `components/commands/close-issue.md:94-100`

## 統合ポイント

- 呼び出し元: `components/commands/review-merge.md`、`components/commands/task.md` Phase 3 手順 5、`components/commands/task-manager.md` Phase 3
- skill: `components/skills/close-issue/SKILL.md`
- テスト: `tests/commands/test-close-issue.sh`

## 注意事項・既知の制限

- GitHub に親を自動 close する設定は確認できなかった（REST API に sub-issue の read endpoint があるのみで、repo 設定にも該当項目がない）。
- plan 作成後に親 chain が変わった場合、承認外の番号は close しない。
