# Test Strategy

## 対象

このリポジトリには Bash で直接実行する shell tests が21本、pytest で実行する Python tests が `tests/scripts/` にある。`tests/hooks/test-approval-hooks.sh`・`test-notify-slack.sh`・`test-tmux-agent-status.sh`・`test-workflow-status.sh`・`test-session-paths.sh`、`tests/scripts/test-verify-session-approved.sh`・`test-check-delivery-snapshot.sh`、`tests/commands/test-workflow-contracts.sh` と全shell scriptへのShellCheckはCI実行されるが、他のcommand contract tests・installer tests・pytestは現状ローカル検証のみである。

根拠: `tests/commands/*.sh`（7本）, `tests/hooks/*.sh`（2本）, `tests/install/*.sh`（2本）, `tests/scripts/*.sh`（4本）, `tests/scripts/test_*.py`（4本）, `site/package.json:4-8`, `.github/workflows/deploy.yml:17-52`, `.github/workflows/test.yml:1-32`

## Hook safety test

`tests/hooks/test-approval-hooks.sh` は destructive command block、read-only/session approval、session temp boundary、cleanup、working repo dynamic defense、guard JSON output を検証する。実行には `jq` と git repository が必要である。CI（`.github/workflows/test.yml`）では `main` への push と `pull_request` のたびに自動実行される（`timeout-minutes: 10`、ローカル実測で約4分）。

```bash
bash tests/hooks/test-approval-hooks.sh
```

根拠: `tests/hooks/test-approval-hooks.sh:1-1385`, `docs/L2_development/module_guides/tests.md`, `.github/workflows/test.yml:1-32`

`tests/hooks/test-notify-slack.sh` は curl をモックし、notify-slack hook が送る状態・本文と `repo`（cwd 末尾のディレクトリ名）を検証する。通常の Stop、子エージェント待ち、明示的な完了、承認・回答待ち、通知本文のエスケープ、Codex の自動承認で送信されないことを確認する。通常名は送信され、空 cwd・`unknown`・空白のみ・201文字以上は `repo` キーが省略され、200文字は送信されることを確認する。CI の `test.yml` で `approval-hooks` job の 2 つ目のステップとして実行される。

```bash
bash tests/hooks/test-notify-slack.sh
```

根拠: `tests/hooks/test-notify-slack.sh`, `.github/workflows/test.yml:19-21`

`tests/hooks/test-tmux-agent-status.sh`（CI の `approval-hooks` job で実行）は偽 tmux を使い、`tmux-agent-status.sh` が window 名へ付けるアイコンを検証する。明示アイコンの付与と既知 prefix の置換、`auto` モードでの Notification タイプ別（🔔・💬）と Stop の workflow 状態別（🔔・💬・⏳・✅）のアイコン選択、実行中 subagent の優先、対応するアイコンがないイベント・不正な JSON・tmux 外での無変更を確認する。一時的な診断ログ（issue #543）については、環境変数なしでは書かないこと、必要な項目の記録、`TMUX_PANE` が空のときの `<unset>`、約100KB 超での切り詰め、ディレクトリなし・書き込み不可でもアイコン更新が止まらないことを、一時ディレクトリへコピーしたスクリプトで確認する。

```bash
bash tests/hooks/test-tmux-agent-status.sh
```

根拠: `tests/hooks/test-tmux-agent-status.sh`, `.github/workflows/test.yml:22-23`

`tests/hooks/test-workflow-status.sh`（CI の `approval-hooks` job で実行）は共通 helper `components/hooks/lib/workflow-status.sh` の `workflow_stop_state` を Stop の payload で検証する。末尾の状態行から `approval`・`answer`・`subagent`・`complete` を読めること、状態行なし・形式不正・要約なし・不正な JSON・`jq` なしが `none` になること、実行中・待機中の subagent が `complete` と状態行なしを `subagent` にし `approval`・`answer` は上書きしないことを確認する。

```bash
bash tests/hooks/test-workflow-status.sh
```

根拠: `tests/hooks/test-workflow-status.sh`, `.github/workflows/test.yml:25-26`

`tests/hooks/test-session-paths.sh`（CI の `approval-hooks` job で実行）は session-approved / session temp path の既定値（repository 別 `<repo-key>`、repository 外は exit 1）、環境変数 override、symlink 経由の helper 解決、不正引数の拒否を検証する。

```bash
bash tests/hooks/test-session-paths.sh
```

根拠: `tests/hooks/test-session-paths.sh:1-87`

## Command workflow contract tests

Markdown command は直接実行可能な application code ではないため、重要な必須句と禁止操作を固定文字列で検査する。

```bash
bash tests/commands/test-mtg.sh
```

`test-mtg.sh` は exact agenda label routing、非線形の検討、明示指示だけでの `/new-issue`、ユーザー主導の close、command/skill contract を確認する。

根拠: `tests/commands/test-mtg.sh:1-57`

```bash
bash tests/commands/test-coding-guidelines.sh
```

`test-coding-guidelines.sh` はReact/Next.js layerの依存順、task/patch routing、代表anti-pattern、local pathやrepository名の混入防止を確認する。

根拠: `tests/commands/test-coding-guidelines.sh:1-53`

```bash
bash tests/commands/test-workflow-contracts.sh
```

`test-workflow-contracts.sh` は既存の docs-sync/init-docs/task/git-pr 境界に加え、`/work` の unified entry、preflight-before-mutation、task-manager delegation、post-delegation cleanup、ordinary/delegated task共有contractを静的検証する。

根拠: `tests/commands/test-workflow-contracts.sh:1-56`

```bash
bash tests/commands/test-work-multi.sh
```

`test-work-multi.sh` は `components/commands/work-multi.md` が `EnterWorktree` 呼び出しと `components/commands/work.md` への委譲のみで構成されゲート定義を重複していないこと、`components/skills/work-multi/SKILL.md` の scope guard、`components/commands/work.md` の worktree パスガードと `worktree-` prefix ベースのブランチ分類、`components/scripts/link-worktree-untracked.sh` の実行権限と `.git`/`.claude` 除外を確認する（issue #296、PR #304）。

根拠: `tests/commands/test-work-multi.sh:1-83`

```bash
bash tests/commands/test-task-manager.sh
bash tests/commands/test-close-issue.sh
bash tests/commands/test-new-issue.sh
```

`test-task-manager.sh` は `/work` のatomic multi-input contract、shared delegated `/task`、task-managerからpreflight/implementation/PR creation重複が除かれていること、independent plan approvals、Ready PR handoff、親エージェントのサブエージェントレビュー・merge（task.md Phase 3）、input-order delivery、cleanup ownershipを検証する。

`test-close-issue.sh` は `close-issue.md` の判定スクリプトを抽出し、mock `gh` の fixture で決定表の各行（子で兄弟 closed / open、親で open sub-issue あり / なし、親子なし open / closed、not planned、親 chain の上方継続と `CHECK_PARENT` による停止・再実行）と、親の完了条件チェック・new-issue の親 Done Criteria 必須化の仕様記述、task.md・review-merge.md・task-manager.md からの呼び出し契約を検証する。

`test-new-issue.sh` は `new-issue.md` が `blocked by` 依存関係の宣言（技術的依存のみ）・単一承認への包含・作成後の native `blocked_by` 設定（sub-issue 紐付けの後・Step 6 の前）・失敗時に rollback せず報告する規則・新しい承認を導入しないことを静的に検証する（issue #492）。`test-approval-hooks.sh` は `gh issue edit <N> --add-blocked-by` が既存の `tool:gh_issue_write:<N>` スコープ内であること、`gh api -X POST .../dependencies/blocked_by` が自動承認されないことを固定する。

根拠: `tests/commands/test-new-issue.sh:1-end`, `tests/commands/test-close-issue.sh:1-end`, `tests/commands/test-task-manager.sh:1-103`

## Installer contract test

`tests/install/test-local-install.sh` は isolated HOME と fixture repository に加え、Git の global/system 設定（`XDG_CONFIG_HOME`・`GIT_CONFIG_GLOBAL`・`GIT_CONFIG_NOSYSTEM`）も隔離して、両 agent の project-local assets・hook・既存指示維持・旧 symlink 更新・`AGENTS.md` → `CLAUDE.md` symlink（既存の通常ファイル・別 symlink は不変で警告）・再実行の冪等性を検証する。`tests/install/test-global-install.sh` は独立した global status line 導入、旧リンク更新、project 設定と home 設定の相互非干渉を確認する。

```bash
bash tests/install/test-local-install.sh
```

`tests/install/test-setup-statusline-for-codex.sh` は fresh config、`[tui]` がない config、既存の複数行 `status_line` を持つ config を isolated HOME で検証する。既存 key と後続 table を維持し、2回目の実行で差分が生じないことも確認する。

```bash
bash tests/install/test-setup-statusline-for-codex.sh
```

根拠: `tests/install/test-local-install.sh:1-264`, `tests/install/test-setup-statusline-for-codex.sh:1-122`

## Shell script functional tests

`tests/scripts/test-link-worktree-untracked.sh` は `components/scripts/link-worktree-untracked.sh` の symlink 挙動を、一時 git リポジトリを使った functional test で検証する（issue #296）。

```bash
bash tests/scripts/test-link-worktree-untracked.sh
bash tests/scripts/test-worktree-status.sh
bash tests/scripts/test-rename-thread.sh
bash tests/scripts/test-verify-session-approved.sh
```

トップレベル untracked ファイル/ディレクトリの symlink、tracked ディレクトリ配下にネストした untracked ディレクトリの symlink、`.git`/`.claude` の除外、再実行時の冪等性、および `components/hooks/lib/session-paths.sh` が解決可能な場合の manifest（`worktree-untracked-symlinks.txt`）書き出しを確認する（issue #318）。`test-worktree-status.sh` は manifest 記録済み symlink のみを status から除外し、実変更を残すことを検証する。`test-rename-thread.sh` は session transcript への custom title 追記、session ID 不在時の no-op、空 title の拒否を検証する。`test-check-delivery-snapshot.sh` は配送先スナップショットの取得・比較・停止条件を検証する（issue #517）。`test-verify-session-approved.sh` は `components/scripts/verify-session-approved.sh` の通過・各拒否クラス（余剰/欠落/未知カテゴリ/不正形式/相対パス/glob/`..`/リポジトリ外/`.git`）・承認範囲ブロック不正の STOP・3回連続 NG の停止とカウンタのリセット・固定 entry テンプレート（偽 `gh` による親 chain 解決を含む）・検証マーカー（hash 束縛・mode 0600）と、マーカーを介した hook の参照可否を検証する（issue #516）。

根拠: `tests/scripts/test-link-worktree-untracked.sh:1-208`, `tests/scripts/test-worktree-status.sh:1-95`, `tests/scripts/test-rename-thread.sh:1-48`, `tests/scripts/test-verify-session-approved.sh:1-205`

## Log analysis script tests

`pyproject.toml` と `uv.lock` は開発用 pytest の依存関係を固定し、`uv sync --locked` は ignore 対象の `.venv/` を作成する。`tests/scripts/` はnative log aggregator のパース・集計ロジックをprivacy-safeな合成log fixtureで検証するpytestテストである。

```bash
uv sync --locked
uv run --locked pytest tests/scripts/
```

根拠: `tests/scripts/test_aggregate_native_logs.py`, `tests/scripts/conftest.py`

## Site build verification

CI と同等の site 検証は Node.js availability を確認してから VitePress build を実行する。

```bash
node --version
npm --version
cd site && npm ci
cd site && npm run docs:build
```

CI は Node.js 24 と `site/package-lock.json` を使う。

根拠: `.github/workflows/deploy.yml:17-42`, `site/package.json:4-14`

## Coverage と未確認事項

- coverage collection と threshold の定義は存在しない。
- `test-approval-hooks.sh`・`test-notify-slack.sh`・`test-tmux-agent-status.sh`・`test-workflow-status.sh`・`test-session-paths.sh`・`test-verify-session-approved.sh`・`test-check-delivery-snapshot.sh`・`test-workflow-contracts.sh` の8本は CI に登録されている。他の13本の shell tests と pytest は CI に登録されていない。ただし全shell testsはShellCheck対象である。
- 2026-08-21 の `/init-docs` 実行では `tests/commands/test-workflow-contracts.sh` の2 assertion が失敗した。`components/commands/task.md` から `/rename` 手順を削除した実装（commit `4f0953a`）に対し、同 test が `/rename` と installed helper の呼び出しを引き続き要求しているためである。確認・修正対象: `tests/commands/test-workflow-contracts.sh:43-46`, `components/commands/task.md`。
- 上記を変更する場合は `site/package.json` または `.github/workflows/` の実体を更新し、この文書も再観測する。
