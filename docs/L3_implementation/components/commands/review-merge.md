# /review-merge specification

## 目的・役割

`components/commands/review-merge.md` は、PR に対する単発（single-shot）の read-only レビュー・判定検証・CI/merge 前検証・squash merge・ローカル `main` 同期・`close-issue` 呼び出しの**唯一の正本（single source of truth）**である。standalone 入口としても、`commands/task.md` Phase 3 および `commands/task-manager.md` Phase 3 から呼ばれる共通のレビュー・merge 手順としても機能する。`/work` のルーティングには組み込まない。

根拠: `components/commands/review-merge.md:1-19`, issue #573

## 動作の概要

1. 入力契約（`caller_mode`: `standalone | task | task-manager`, `pr`, `issue`, `approved_plan`, `full_validation_evidence`, `rebuttals`）を受け取り、mutation 前に PR 状態（OPEN・非 Draft・base が `main`・非 fork）と `headRefOid` を検証・固定する。
2. プライマリレビュアーとして Antigravity CLI（`agy`）を read-only サンドボックスで起動し、6観点（完了条件・承認済みプラン一致と未申告逸脱・テスト・docs/L3・規約・セキュリティ/プライバシー）と必須6行 `criteria` の判定フォーマットで単発レビューを実行する。`agy --sandbox` ではネットワーク通信が制限されるため、親が `gh pr view`・`gh pr diff`・`gh pr checks` の出力とレビュープロンプトを `/tmp/claude-code-kit/$SESSION_ID/` 配下の一時ファイルに書き出し、`agy --model gemini-4-neon-medium --mode plan --sandbox --disable-slash-commands --print-timeout <limit> --add-dir <SESSION_TMP_DIR> -p "<プロンプト>"`（`--effort` 指定なし）で起動する。親自身がすでに AGY である場合、`agy` 未導入の場合、または認証エラー・モデル利用不可・sandbox 制約・非ゼロ終了・タイムアウト・空出力など起動/実行失敗時は新規コンテキストの read-only サブエージェントへフォールバックする（正常な `changes_requested` や判定フォーマット不正ではフォールバックしない）。初回レビュー（`rebuttals: none`）では実装者の会話履歴・推論・根拠（rationale）を一切渡さず独立レビューさせ、再評価時に `rebuttals` が渡された場合は一次証拠（承認済み仕様・呼び出し元・テスト・実コード/diff）を直接 Read して検証する（1つの blocking 指摘につき最大1回）。使用したバックエンドは `review_result.reviewer_backend`（`AGY` または `sub-agent (fallback: <理由>)`）と最終報告に記録する。
3. 判定が `changes_requested` の場合はコード編集・commit・push を一切行わず、blocking/non-blocking 指摘を添えて `status: changes_requested` を返す（`standalone` では最終報告を出力して未 merge で終了）。
4. 判定が `approve` の場合のみ、CI/merge 前検証（全 check success 必須、pending 上限待機、0件+ワークフロー時の再確認、CI 不在時のみのローカルテスト/`full_validation_evidence` 厳密 SHA 一致再利用）→ `--match-head-commit` 付き squash merge → ローカル `main` 同期（`.claude/worktrees/` 内は `git fetch origin` のみ、失敗時は report-only で `status: merged` を維持）→ `commands/close-issue.md` 呼び出しを実行し、構造化出力（`status`, `pr_url`, `reviewed_head_sha`, `review_result`, `merge_result`, `close_issue_result`, `stop_reason`, `log_events`）を返す。

根拠: `components/commands/review-merge.md:21-190`

## 主要な判定ロジック

- **全モードでの編集禁止**: `standalone` を含む全モードで、ソースコード編集・ファイル変更・`/git-commit`・commit・`git push`・PR ブランチへの checkout による修正・リトライループ・PR 作り直し・`/git-pr` 再実行・force push・ブランチ削除・worktree 作成・stash 操作を禁止する。
- **作業ツリーの扱い**: `standalone` では `git status --porcelain` が空でなければ変更を加えず `status: stopped` で停止する（merge 後のローカル `main` 同期で未コミット変更を損なわないため）。`task` / `task-manager` モードでは dirty の扱いを `/work` のゲートが所有するため、dirty を理由に停止しない。
- **判定検証**: `criteria` の6行が1つでも欠落・空欄なら形式不正として `status: changes_requested` を返す。`reviewed_head_sha` が現在の PR head と異なる場合は単発呼び出し内で最大2回まで再試行し、3回連続で無効なら `status: stopped` で停止する。個人情報・秘密情報の検出（観点 6）は常に blocking かつ反証不可（non-rebuttable）とし、観点 6 への `rebuttals` は常に却下する。`rebuttals` による再評価は1つの blocking 指摘につき最大1回とし、一次証拠で明確に反証できた指摘のみ解消とみなす。
- **CI/merge 前検証**: CI が失敗した PR をローカルテスト成功で merge してはならない（失敗時は `status: ci_failed`）。`full_validation_evidence` は CI 不在時に current head / current latest `origin/main` が `validated_head_sha` / `validated_base_sha` と完全一致する場合のみ再利用する。
- **親 chain と close-issue**: `standalone` は開始時に親 chain を read のみで解決して宣言に含め、merge 成功後に解決済み番号のみを `commands/close-issue.md` に渡す。`task` / `task-manager` でも merge 成功後に read のみで解決して渡す。`close-issue` の失敗・保留は merge 結果に影響しない。
- **ログ記録**: `standalone` ではファイルへ追記せず `log_events` と最終報告に事実を含め、追記用の `/work` 実行を提案する。`task` / `task-manager` では `log_events` を呼び出し元へ返す。

根拠: `components/commands/review-merge.md:11-190`

## 重要な設計判断

- レビュー観点・判定フォーマット・CI 検証・squash merge・ローカル `main` 同期・`close-issue` 呼び出しの唯一の正本を `task.md` Phase 3 から `review-merge.md` へ移し、レビュアー機構の変更時に `task.md` を編集せずに済む構造にした（issue #573）。
- `review-merge.md` から実装・修正責務（checkout・編集・commit・push・リトライループ）を完全に分離し、修正と最大3回のリトライループは `task.md` Phase 3 / `task-manager.md` Phase 3 に集約した。
- command は複数の実行環境で共有されるため、実行環境固有のツール名を使わず「サブエージェント」と能力・状況で記述する。
- プライマリレビュアーとして外部 CLI の `agy` を `--model gemini-4-neon-medium` 固定・`--effort` 非指定・`--sandbox` 有効で起動することで、Claude Code / Codex 実装に対するクロスモデルレビューとトークン効率を両立させつつ、親自身が AGY の場合や `agy` 利用不可・起動失敗時はサブエージェントへ安全にフォールバックする（issue #575）。`-p` は直後のトークンをプロンプト文字列として解釈するため、他フラグの後に配置する。

## 統合ポイント

回答・レビュアー待ちの応答には `/work` の通知契約に従い状態を記載する。`standalone` で完了の状態行は squash merge と必要なローカル取り込みの両方が成功した場合に記載する。

- 呼び出し元: ユーザー（`standalone`）、`components/commands/task.md` Phase 3（`caller_mode: task`）、`components/commands/task-manager.md` Phase 3（`caller_mode: task-manager`）
- 呼び出し先: `components/commands/close-issue.md`（merge 成功かつ issue ありの場合のみ）
- skill: `components/skills/review-merge/SKILL.md`
- テスト: `tests/commands/test-task-manager.sh`, `tests/commands/test-workflow-contracts.sh`

## 注意事項・既知の制限

- `/work` のルーティングには組み込まれない。
- `standalone` で `changes_requested` や `ci_failed` になった場合は自動修正を行わず未 merge で終了するため、ユーザー側で修正・push してから再実行する。

## 変更履歴（git log より自動生成）

- 912cd0a feat(#575): use agy CLI as primary PR reviewer with sub-agent fallback
- 9964359 feat(#574): add evidence-based blocking finding dispositions and PR comment logging (#577)
- 4181dfb feat(#573): move review-and-merge source of truth to review-merge.md (#576)
- b0c3157 feat(#550): limit the session-approved marker to the Phase 1 guard with release and amend (#551)
- 390bb31 feat(#510): check parent Done Criteria before closing it in close-issue (#511)
- e5ce646 feat(#505): report workflow state in Slack notifications (#506)
- 6ff841c feat(#484): remove the work-run observability feature (#496)
- dca08bd feat(#491): add close-issue command that closes issues and parent chains (#494)
- 2bf99da feat(#471): let AI agents auto-append to mistake and workflow-stop logs (#472)
- 1cde7c0 feat(#451): remove stash handling from /review-merge and task.md Phase 3 (#452)
