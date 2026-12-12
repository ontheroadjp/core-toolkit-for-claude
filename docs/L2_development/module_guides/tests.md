# tests/

hook および各種スクリプトの動作検証スクリプトを置くディレクトリ。

## ディレクトリ構造

```
tests/
├── hooks/
│   └── test-approval-hooks.sh   ← PreToolUse hook の自動テストスクリプト
├── commands/
│   ├── test-mtg.sh                ← agenda / mtg workflow contract
│   ├── test-coding-guidelines.sh  ← coding guideline contract
│   ├── test-workflow-contracts.sh ← docs-sync/init-docs/task/git-pr 間の契約
│   ├── test-work-multi.sh         ← work-multi contract（issue #296）
│   ├── test-close-issue.sh        ← close-issue decision table and caller contract
│   ├── test-new-issue.sh          ← new-issue blocked_by contract（issue #492）
│   └── test-task-manager.sh       ← task-manager orchestration contract
├── install/
│   └── test-install.sh          ← installer symlink contract の自動テストスクリプト
└── scripts/
    ├── test-link-worktree-untracked.sh ← untracked symlink の functional test（issue #296）
    └── test_analyze_*.py            ← ログ解析 scripts の pytest suite
```

## test-approval-hooks.sh

`components/hooks/auto-approve-readonly.sh`、`components/hooks/guard-destructive-cmd.sh`、
`components/hooks/cleanup-session.sh` の動作を shell レベルで検証する。

### テストケースの分類

| カテゴリ | 内容 |
|---|---|
| 破壊的 Bash のブロック | `rm -rf /` などの破壊的コマンドが block decision を返すことを確認 |
| session-approved があっても破壊的操作はブロック | session-approved を持っていても破壊的操作は通過しない |
| 読み取り専用の承認 | `ls`・`git status` などが自動承認されることを確認 |
| session-approved による承認 | 事前登録したツール・ファイルが自動承認されることを確認 |
| session temp 配下の Write/Edit 承認 | セッション temp ディレクトリ内の書き込みが承認されることを確認 |
| session temp 範囲外のフォールバック | temp 範囲外パスはユーザー確認へ戻ることを確認 |
| symlink 解決 | symlink 先が temp 外の場合はフォールバックすることを確認 |
| cleanup hook の動作 | `[workflow-status:complete]` で終わる Stop では session state が削除され、承認待ち・回答待ち・subagent 待ち・状態行なし・不正な payload・実行中の subagent がある Stop では残ることを確認 |
| write-effect/ambiguous のフォールバック | 分類不能なコマンドがユーザー確認へ戻ることを確認 |
| guard-destructive-cmd.sh の JSON 出力 | JSON block decision が正しく出力されることを確認 |
| working repo 動的防御 | repo 内 Write/Edit/apply_patch・rm -rf が承認または WIP commit されることを確認 |

### 実行方法

```bash
bash tests/hooks/test-approval-hooks.sh
```

全テスト PASS で終了コード 0 を返す。FAIL があると終了コード 1 で終了し、失敗したテストケース名を表示する。

## command contract tests

`test-mtg.sh` はagenda routing、ユーザー主導の close、`/new-issue` の明示指示ゲート、Facts / Assessment / Opinions / Proposals による詳細検討を検証する。`test-coding-guidelines.sh` はReact/Next.js layerの依存順・routing・repository非依存性、`test-workflow-contracts.sh`（CI の `approval-hooks` job で実行。`rg` がなければ `grep -qF` を使う）は docs-sync/init-docs/task/git-pr 間の契約、`test-work-multi.sh` は worktree isolation、`test-task-manager.sh` はbatch orchestrationを固定文字列で検証する。

```bash
bash tests/commands/test-mtg.sh
bash tests/commands/test-coding-guidelines.sh
bash tests/commands/test-workflow-contracts.sh
bash tests/commands/test-work-multi.sh
bash tests/commands/test-task-manager.sh
bash tests/commands/test-close-issue.sh
bash tests/commands/test-new-issue.sh
```

## test-link-worktree-untracked.sh

`components/scripts/link-worktree-untracked.sh` の symlink 挙動を一時 git リポジトリで functional に検証する（issue #296）。

```bash
bash tests/scripts/test-link-worktree-untracked.sh
```

## test-verify-session-approved.sh

`components/scripts/verify-session-approved.sh` の通過・拒否・STOP・マーカー、Phase 2 以降の entry を追記しないこと、`release`・`amend`、issue 番号なしの検証（issue #550）と、マーカーを介した hook の参照可否を一時 git リポジトリで検証する（issue #516）。同一 session id の2つの repository を同時に処理し、session-approved・マーカー・approved-scope・tmp が混ざらないこと（分離を外すと検出されること）も検証する（issue #524）。このテストは偽 `gh` を使い、CI の `approval-hooks` job で実行される。

```bash
bash tests/scripts/test-verify-session-approved.sh
```

## test-check-delivery-snapshot.sh

`components/scripts/check-delivery-snapshot.sh` の取得（資格情報・タグ名・ローカルパスを含まない）、一致、各種不一致（URL・pushurl・followTags・mirror・タグ・サブモジュール・repo・base・作業ブランチ）の停止（キー名のみ出力）、scope 不一致・スナップショットなし・未解決の停止、hook によるスナップショットへの Write block を検証する（issue #517）。

```bash
bash tests/scripts/test-check-delivery-snapshot.sh
```

## test-install.sh

fixture repository と一時 HOME を作成して `install.sh` を2回実行し、Claude Code / Codex CLI の template symlink、legacy target 非作成、再実行の idempotence を検証する。

```bash
bash tests/install/test-install.sh
```

### 前提条件

- `components/hooks/auto-approve-readonly.sh`、`components/hooks/guard-destructive-cmd.sh`、`components/hooks/cleanup-session.sh` が存在すること
- `jq` がインストールされていること
- git リポジトリ内で実行すること
