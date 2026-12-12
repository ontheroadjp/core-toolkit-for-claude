# /review-merge specification

## 目的・役割

`components/commands/review-merge.md` は、任意の既存 PR（`/task` 以外で作成した PR を含む）を `commands/task.md` の Phase 3 と同じルールでレビューし、approve なら squash merge する standalone 入口である。`/work` のルーティングには組み込まない。

根拠: `components/commands/review-merge.md:1-14`, issue #449

## 動作の概要

引数（`#N`・`N`・PR URL）の PR を検証し、task.md Phase 3 に従って新規コンテキストのサブエージェントでレビュー（最大3回）し、approve なら `--match-head-commit` 付き squash merge とローカル main 取り込みまで行う。最終報告にはレビュー回数と各回の判定、merge 結果、non-blocking 指摘の一覧を含める。

根拠: `components/commands/review-merge.md:16-76`

## 主要な判定ロジック

- PR が OPEN・非 Draft・base が `main`・非 fork でなければ停止する。head SHA は取得して固定する。PR 作成者は制限しないが、push できないブランチの修正は行わず停止する。
- issue は PR 本文の `Closes` / `Fixes` / `Resolves` から取得し、なければ PR 本文を完了条件の基準にする。L3 が存在しない repo では観点 4 を N/A の `ok` とし、criteria の6行は維持する。
- changes_requested の修正は実行中の親が `gh pr checkout` で PR ブランチへ移って行う。作業ツリーはユーザー所有のため、開始時に clean でなければ変更せず停止して「clean にして再実行」を促す（stash しない）。
- merge 後の終了状態: 通常は `main`（`.claude/worktrees/` 内では fetch のみで修正開始前のブランチ）。stash は一切作らない。取り込み失敗は想定外のため停止せず、最終報告に「merge 済み・ローカル main 未同期」と実行コマンドを記載する。
- 明示呼び出し自体が approve 後 merge の承認で、approve 後の確認は挟まない。停止条件は task.md と同じ。

根拠: `components/commands/review-merge.md:18-64`

- 親 chain の事前承認: 開始時に PR の issue 番号から親・祖先を read のみで解決し、宣言に含める。明示呼び出しが承認で、解決した番号だけを close-issue に渡す（session-approved には含めない。#550）。squash merge 成功後に `commands/close-issue.md` を実行し、結果を最終報告に含める（失敗は merge 結果に影響しない）（issue #491）。

根拠: `components/commands/review-merge.md:30-31,60-68`

## 重要な設計判断

- 手順の正本は task.md Phase 3 のまま保ち、この command には差分だけを置く（二重管理の回避）。判定フォーマットは複製せず、契約テストが複製の不在を検査する。
- command は複数の実行環境で共有されるため、実行環境固有のツール名を使わず「サブエージェント」と能力・状況で記述する。サブエージェントを起動できない環境では何もせず報告して終了する。

## 統合ポイント

回答・レビュアー待ちの応答には `/work` の通知契約に従い状態を記載する。完了の状態行は squash merge と必要なローカル取り込みの両方が成功した場合に記載する。

- 正本: `components/commands/task.md`「Phase 3: 親エージェントによる Ready PR レビュー・merge」
- skill: `components/skills/review-merge/SKILL.md`
- テスト: `tests/commands/test-task-manager.sh`
- 呼び出し元: ユーザーまたはサブエージェントを起動できる親（task.md の handoff 分岐経由）

## 注意事項・既知の制限

`/work` から呼ばれない。`/task` の通常モードでサブエージェントを起動できなかった場合の handoff 後に使う想定。

## ミス・停止ログへの自動追記

standalone は plan 承認を持たず、ユーザーの作業ツリーを変更しないため、ログファイルへは追記しない。共有契約のうち「作業ブランチが無い場面」の扱いだけを適用し、事象を最終報告に事実のまま含めて、追記用の `/work` 実行を提案する。

根拠: `components/commands/review-merge.md:34`

## 変更履歴（git log より自動生成）

- b7ba81a feat(#550): limit the session-approved marker to the Phase 1 guard with release and amend
- 390bb31 feat(#510): check parent Done Criteria before closing it in close-issue (#511)
- e5ce646 feat(#505): report workflow state in Slack notifications (#506)
- 6ff841c feat(#484): remove the work-run observability feature (#496)
- dca08bd feat(#491): add close-issue command that closes issues and parent chains (#494)
- 2bf99da feat(#471): let AI agents auto-append to mistake and workflow-stop logs (#472)
- 1cde7c0 feat(#451): remove stash handling from /review-merge and task.md Phase 3 (#452)
- 179997d feat(#449): add standalone /review-merge command and skill (#450)
