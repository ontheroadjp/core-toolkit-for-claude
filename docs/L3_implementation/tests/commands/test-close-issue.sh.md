# `tests/commands/test-close-issue.sh`

## 目的・役割

`close-issue.md` の判定スクリプトと呼び出し契約を検証する shell test。

## 動作の概要

command spec の `bash close-issue-plan` ブロックを awk で抽出し、mock `gh`（fixture JSON を `gh api repos/:owner/:repo/issues/<N>...` に応じて返す）を PATH に置いて実行する。ケース: 子で兄弟全 closed / 兄弟 open、親で open sub-issue あり / 全 closed、親子なし open / closed、not planned の NOTE、親 chain の上方継続と祖先での保留。続いて task.md・review-merge.md・task-manager.md が close-issue を呼ぶこと、親 chain が検証スクリプトにより事前承認 entry として追記されること（#517）、`/work` に含まれないことを文字列で検証する。

呼び出し契約のアサーションは #550 で、親 chain を verifier が session-approved へ追記する旧記述から、呼び出し元が merge 後に解決して渡す記述へ更新した（`task.md` に旧記述が残らないことも確認する）。

根拠: `tests/commands/test-close-issue.sh:1-end`

## 重要な設計判断

実 GitHub API を呼ばず fixture で決定論的に検証する。spec 内スクリプトを抽出して実行するため、spec と検証対象が一致する。

## 統合ポイント

- 対象: `components/commands/close-issue.md`、`components/commands/task.md`、`components/commands/review-merge.md`、`components/commands/task-manager.md`
- 実行: `bash tests/commands/test-close-issue.sh`（profile の `test:close-issue`）

## 注意事項・既知の制限

CI の `.github/workflows/test.yml` には登録されていない（他の command テストと同様）。

## 変更履歴（git log より自動生成）

- b7ba81a feat(#550): limit the session-approved marker to the Phase 1 guard with release and amend
- 0f71da3 docs(#517): narrow deviation rule and Step 2 plan scope to Phase 1 (#523)
- 390bb31 feat(#510): check parent Done Criteria before closing it in close-issue (#511)
- dca08bd feat(#491): add close-issue command that closes issues and parent chains (#494)
