# /close-issue specification

## 目的・役割

`components/commands/close-issue.md` は、issue を close し、その親の native sub-issue が全て closed になった場合は、親の完了条件（Done Criteria）を確認し、全て達成されている場合に限り親・祖先 chain も close する standalone command である（issue #491、親の完了条件チェックは issue #510）。GitHub は子 issue を PR の `Closes #N` で close するが、native sub-issue の親は close しないため、`/review-merge` と `/task` Phase 3 の merge 後に決定論的に親を close する手順として分離した。`/work` のルーティングには組み込まない。

根拠: `components/commands/close-issue.md:1-8`

## 動作の概要

引数の issue 番号について、`gh api repos/:owner/:repo/issues/<N>[/parent|/sub_issues]`（GET のみ）で状態を取得し、判定スクリプト（command 内の `bash close-issue-plan` ブロック）が `CLOSE` / `CHECK_PARENT` / `ALREADY_CLOSED` / `HOLD` / `STOP` / `NOTE` 行を出力する。agent は `CLOSE` 行を `gh issue close` で実行し、`CHECK_PARENT` の親は完了条件チェックを行って全て達成なら close し（判定スクリプトを親で再実行して上位へ進む）、close した issue（親を含む）、保留した親と理由、not planned の close reason、未 close とその理由を報告する。

根拠: `components/commands/close-issue.md:32-104`

## 主要な判定ロジック

- 対象に open な sub-issue があれば何も close せず `STOP`（exit 2）。
- 対象が closed なら `ALREADY_CLOSED`、sub-issue を持たない open なら `CLOSE`、sub-issue を持ち全て closed の open な対象は `CHECK_PARENT`（出力はここで終わる）。その後 `/parent` を辿り、親の sub-issue のうち対象（chain 上の直前の issue）以外に open があれば `HOLD` で止まり、なければ open な親は `CHECK_PARENT` で止まる（既に closed なら `ALREADY_CLOSED` として上位へ繰り返す）。
- `state_reason` が `not_planned` の closed な sub-issue は closed と数え、`NOTE` で reason を報告する。
- 子で兄弟に open がある場合も、対象自身が open なら対象は close する（親には触れない）。

根拠: `components/commands/close-issue.md:36-77`

## 重要な設計判断

- close 対象の抽出はスクリプトと API 状態で決め、LLM に任せない。ただし親を実際に close するかどうかは、親の完了条件チェック（本文の `## Done Criteria` を項目ごとに「達成 / 未達 / 判定不能」へ分類し、根拠を残す）で決める。全項目が達成の場合だけ close し、未達・判定不能・完了条件なしは保留して報告する。子 issue が全て closed でも親の目的が満たされているとは限らないためである。テスト（`tests/commands/test-close-issue.sh`）は command 内のスクリプトを抽出して mock `gh` で実行するため、spec と検証対象が乖離しない。
- 親 close は呼び出し元（`/task` Phase 3、`/review-merge`）が merge 後に read のみの API で解決して渡した番号に限る。session-approved は Phase 1 のガードだけで、親 chain の番号を含めない（#550。#517 で verifier が追記していた固定 entry を廃止）。hook の番号スコープ分岐は変更しない（別 issue）。
- close-issue の失敗・未 close は merge 結果に影響させない。

根拠: `components/commands/close-issue.md:10-16`, `components/commands/close-issue.md:95-114`

## 統合ポイント

- 呼び出し元: `components/commands/review-merge.md`、`components/commands/task.md` Phase 3 手順 5、`components/commands/task-manager.md` Phase 3
- skill: `components/skills/close-issue/SKILL.md`
- テスト: `tests/commands/test-close-issue.sh`

## 注意事項・既知の制限

- GitHub に親を自動 close する設定は確認できなかった（REST API に sub-issue の read endpoint があるのみで、repo 設定にも該当項目がない）。
- 解決後に親 chain が変わった場合、承認外の番号は close しない。

## 変更履歴（git log より自動生成）

- b7ba81a feat(#550): limit the session-approved marker to the Phase 1 guard with release and amend
- 0f71da3 docs(#517): narrow deviation rule and Step 2 plan scope to Phase 1 (#523)
- 390bb31 feat(#510): check parent Done Criteria before closing it in close-issue (#511)
- dca08bd feat(#491): add close-issue command that closes issues and parent chains (#494)
