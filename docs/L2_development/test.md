# Test Strategy

## 対象と共有入口

Shell 検証スクリプトは `tests/{hooks,commands,install,scripts}/`、Python pytest suite は `tests/scripts/` に配置されている。CI とローカルの共有検証入口は `tests/run-ci.sh` である。

```bash
bash tests/run-ci.sh
```

引数なしで実行すると `approval-hooks`・`installer-tests`・`workflow-tests`・`shellcheck`・`site-build` を実行する。`docker-integration` は起動中の Docker が必要なため含まれず、個別に指定する。グループ単体での実行は `bash tests/run-ci.sh <group>` を用いる。

`/task` では変更に関係するテストをローカルで実行し、全検証は CI に任せる。merge には対象 head の `ci-gate` 成功が必須である。

根拠: `tests/run-ci.sh:1-82`, `.github/workflows/test.yml`, `.github/workflows/deploy.yml`

## Hook safety / status / session-path tests（CI `approval-hooks` グループ）

```bash
bash tests/hooks/test-approval-hooks.sh
bash tests/hooks/test-notify-slack.sh
bash tests/hooks/test-tmux-agent-status.sh
bash tests/hooks/test-workflow-status.sh
bash tests/hooks/test-session-paths.sh
```

- `test-approval-hooks.sh`: `auto-approve-readonly.sh`・`guard-destructive-cmd.sh`・`cleanup-session.sh` の破壊的操作ブロック、read-only/session 承認、session temp 境界、repo 内の編集・削除の承認が Git の状態を変えないこと、`main` への `git commit` の拒否、許可リストのコマンドの実行・書き込みオプションと `.git`・agent 設定ファイルへの書き込みの除外、コンテナ worker の `/tmp` 書き込み境界、環境変数の一括出力のブロック、guard JSON 出力を検証する（要 `jq`・git repository）。
- `test-notify-slack.sh`: `curl` モックで状態判定・秘匿フィルタ・`repo` 解決・ペイン URL 付与・Codex 自動承認時の非通知を検証する。`Stop`、`Notification`、Codex の `PermissionRequest` フォールバックでは、ホストとコンテナの送信回数を比較し、権限確認の応答が `{}` のままであることも確かめる。
- `test-tmux-agent-status.sh`: 偽 `tmux` で `tmux-agent-status.sh` の絵文字付与・prefix 正規化・`auto` モード・診断ログ opt-in を検証する。
- `test-workflow-status.sh`: `components/hooks/lib/workflow-status.sh` の `workflow_stop_state` 判定を検証する。
- `test-session-paths.sh`: `components/hooks/lib/session-paths.sh` の repository 別パス・オーバーライド優先順位・symlink 解決・不正引数拒否・安定したセッション ID がない場合の失敗と、`work-dir.txt` が指す linked worktree だけが main checkout の状態を使うことを検証する。

根拠: `tests/hooks/`, `tests/run-ci.sh:14-24`

## Command workflow contract tests

Markdown command 仕様の必須契約・禁止操作・境界を固定文字列または決定表 fixture で検査する。

```bash
# CI 登録済み（approval-hooks / workflow-tests グループ）
bash tests/commands/test-workflow-contracts.sh
bash tests/commands/test-work-multi.sh
# 配布の確認で install.sh を実行するため PyYAML が必要（ローカルでは、なければその確認だけ省く）
bash tests/commands/test-work-host.sh
bash tests/commands/test-task-manager.sh
bash tests/commands/test-task-manager-parent.sh
bash tests/commands/test-playbooks-principles.sh

# ローカル検証
bash tests/commands/test-mtg.sh
bash tests/commands/test-coding-guidelines.sh
bash tests/commands/test-close-issue.sh
bash tests/commands/test-new-issue.sh
```

`test-playbooks-principles.sh` は、`components/principles/INDEX.md` の一覧と実ファイルの双方向の一致、各ファイルの構成と行数、Playbook の差し込み先と中核の原則の数、所有範囲の節が Playbook に戻っていないこと、調査モジュールが `/how`・`/why` の手順を複製していないこと、試作モジュールの書き込み先と禁止事項、参照切れ、優先順位と適用場面、一括読みと再読の禁止、`/task` の Phase 1・Phase 3 からの参照、サイト3言語の原則一覧、PR テンプレートの記録形式を検証する。一覧・ファイル・見出しなどを崩した一時コピーで失敗することも確認する。

`test-work-host.sh` は、`work-host.md` の名前付きコードブロックを取り出して実行し、入力の検証、toolkit の資産の固定、レビュー用データの作成を確かめる。CI では、PyYAML がなければスキップせず失敗する。

`test-task-manager-parent.sh` は、`task-manager-parent.md` の取り込みのコードブロックを取り出し、一時的な Git リポジトリで `pending-log.sh` と合わせて実行する。

根拠: `tests/commands/`, `tests/run-ci.sh:14-46`

## Installer contract tests

isolated HOME と fixture repository を使い、project-local / global インストーラーおよび Codex status line 設定の冪等性・非干渉性を検証する。

```bash
# CI 登録済み（installer-tests グループ）
bash tests/install/test-local-install.sh
bash tests/install/test-global-install.sh
bash tests/install/test-setup-statusline-for-codex.sh

# ローカル検証
bash tests/install/test-install.sh
```

`install.sh` が PR ワークフローの解析に使うため、Python 3 の PyYAML が必要である。

根拠: `tests/install/`, `tests/run-ci.sh:26-31`, `.github/workflows/test.yml`

## Shell script functional tests

```bash
# CI 登録済み（approval-hooks グループ）
bash tests/scripts/test-verify-session-approved.sh
bash tests/scripts/test-check-delivery-snapshot.sh

# CI 登録済み（workflow-tests グループ。偽の docker を使うため Docker は不要）
bash tests/scripts/test-container-worker.sh
# install.sh を実行するため PyYAML が必要
bash tests/scripts/test-link-worktree-untracked.sh
# 偽の gh を使うため GitHub の認証は不要
bash tests/scripts/test-merge-pr.sh
bash tests/scripts/test-list-backlog.sh
bash tests/scripts/test-require-pr-for-main.sh
# 一時的な Git リポジトリだけを使う
bash tests/scripts/test-pending-log.sh

# CI 登録済み（docker-integration グループ。Linux・非 root・起動中の Docker が必要）
bash tests/scripts/test-container-worker-docker.sh

# ローカル検証
bash tests/scripts/test-worktree-status.sh
bash tests/scripts/test-rename-thread.sh
```

`test-container-worker-docker.sh` は、Claude Code・Codex CLI・Antigravity CLI の代わりに `tests/fixtures/container-worker/` の偽の CLI を使うため、ログインも有料 API も不要である。toolkit のコピーに実行ごとの volume 名とイメージ tag を設定して動かすので、本番のログイン用 volume とイメージには触れない。終了時に自分のコンテナ・volume・イメージを削除する（build cache とベースイメージは残る）。Docker を使えない場合はスキップせず失敗する。

根拠: `tests/scripts/`, `tests/fixtures/container-worker/`, `tests/run-ci.sh`

## Python script tests（ローカル検証）

`pyproject.toml` と `uv.lock` で開発用 pytest 依存を固定している。`tests/scripts/test_aggregate_native_logs.py` が合成ログ fixture で `scripts/aggregate_native_logs.py` のパース・集計・CLI 契約と、偽の `docker` を使ったコンテナ worker のログの取り込み、読めない場合の動作を検証する。`tests/scripts/test_analyze_playbook_principles.py` は偽の `gh` を使い、`scripts/analyze_playbook_principles.py` の新旧の形式の記録の解析、複数の Playbook を使った PR を含む集計、リポジトリごとのログの分離と紐付け、ログがない場合の扱い、後続 PR の検出、失敗時の終了コードを検証する。`tests/scripts/test_analyze_worker_friction.py` は合成した worker の実行ログと3つの CLI のログを使い、`scripts/analyze_worker_friction.py` の集計、期間の指定、不正な記録の扱い、会話ログとの二重計上がないこと、ログの本文が出力に含まれないことを検証する。`container-worker.sh` が書いたログを集計できることは、`tests/scripts/test-container-worker.sh` が検証する。

```bash
uv sync --locked
uv run --locked pytest tests/scripts/
```

根拠: `pyproject.toml`, `uv.lock`, `tests/scripts/test_aggregate_native_logs.py`, `tests/scripts/test_analyze_playbook_principles.py`, `tests/scripts/test_analyze_worker_friction.py`, `tests/scripts/conftest.py`

## ShellCheck と VitePress site ビルド

```bash
bash tests/run-ci.sh shellcheck
node --version && npm --version
bash tests/run-ci.sh site-build
```

CI は全 `*.sh` に対する `shellcheck -x` と、Node.js 24 + `site/package-lock.json` での `npm run docs:build` を検証する。カバレッジ計測・閾値は定義されていない。

根拠: `tests/run-ci.sh:53-61`, `.github/workflows/deploy.yml`, `.github/workflows/test.yml`
