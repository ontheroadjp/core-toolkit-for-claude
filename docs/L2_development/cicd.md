# CI/CD

## 対象 workflow

このリポジトリには `.github/workflows/` 配下に 2 件の CI/CD 定義がある。

- `.github/workflows/deploy.yml`（`Deploy VitePress site to GitHub Pages`）: `main` への push と手動実行（`workflow_dispatch`）で起動し、VitePress site を GitHub Pages へ deploy する。
- `.github/workflows/test.yml`（`Approval Hooks Test`）: `main` への push と `pull_request` で起動し、`tests/run-ci.sh` の各グループ（`approval-hooks`、`installer-tests`、`workflow-tests`、`site-build`、`shellcheck`、`docker-integration`）を実行する。PR では、全ジョブの結果を `ci-gate` が判定する。

根拠: `.github/workflows/deploy.yml:1-52`, `.github/workflows/test.yml`

## 権限と同時実行制御

`deploy.yml` は GitHub Pages 公開のため `contents: read`・`pages: write`・`id-token: write` を要求し、concurrency group `pages` で進行中の deploy を中断しない設定である。`test.yml` の `installer-tests`・`workflow-tests`・`site-build`・`docker-integration` は `contents: read` を指定する。

根拠: `.github/workflows/deploy.yml:8-15`, `.github/workflows/test.yml`

## 各ジョブの構成

- **build / deploy (`deploy.yml`)**: `ubuntu-latest` で Node.js 24 と `site/` の `npm ci` を準備し、`bash tests/run-ci.sh site-build` で生成した `site/.vitepress/dist` を `actions/deploy-pages@v5` で GitHub Pages へ deploy する。
- **approval-hooks (`test.yml`)**: `ubuntu-latest`（`timeout-minutes: 10`）で `bash tests/run-ci.sh approval-hooks` を実行する（hook safety・notify-slack・tmux-agent-status・workflow-status・session-paths・verify-session-approved・check-delivery-snapshot・workflow-contracts）。
- **installer-tests (`test.yml`)**: 仮想環境に PyYAML を導入後、`bash tests/run-ci.sh installer-tests` でローカル・グローバルインストーラーおよび Codex statusline 設定を検証する。
- **workflow-tests (`test.yml`)**: `ripgrep` と、仮想環境の PyYAML を導入後、`bash tests/run-ci.sh workflow-tests` で `/work-multi` と `/task-manager` の契約、親 issue の経路の契約と取り込みの動作、`/work-host` の仕様内のコマンドの動作と配布、Playbook と原則の整合、`container-worker.sh`（偽の `docker` を使用）、`link-worktree-untracked.sh`、`merge-pr.sh`・`list-backlog.sh`・`require-pr-for-main.sh`（偽の `gh` を使用）、`pending-log.sh` を検証する。
- **site-build (`test.yml`)**: Node.js 24 と `site/` の `npm ci` を準備し、PR 上で `bash tests/run-ci.sh site-build` を検証する。
- **shellcheck (`test.yml`)**: `bash tests/run-ci.sh shellcheck` で、`node_modules`・`site/node_modules`・`.git` を除く全 `*.sh` に `shellcheck -x` を実行する。
- **docker-integration (`test.yml`)**: `timeout-minutes: 15` で `bash tests/run-ci.sh docker-integration` を実行し、Claude Code・Codex CLI・Antigravity CLI の worker イメージを build して、実際の Docker で `container-worker.sh` のマウント権限、session temp ディレクトリ、並行実行の可否、3つの CLI による読み取り専用のレビュー実行、イメージがない場合の自動 build、イメージ内での toolkit のテスト2件（`test-link-worktree-untracked.sh`・`test-merge-pr.sh`）の成功、イメージ内の `gh` の動作と、偽の GitHub トークンが worker だけに届くこと、コンテナの除去、実行ログの記録と、`scripts/aggregate_native_logs.py` による worker のログの読み取りを検証する。各 CLI の認証情報と secrets は使わない。
- **ci-gate (`test.yml`)**: PR だけで起動し、`needs` に挙げた他の全ジョブの結果を判定する。失敗・キャンセルが1件でもあれば失敗する。スキップは許容するが、成功が1件以上必要である。

根拠: `.github/workflows/deploy.yml`, `.github/workflows/test.yml`, `tests/run-ci.sh:1-82`

## 必須 check `ci-gate`

`components/scripts/require-pr-for-main.sh` が作る ruleset は、CI の check として `ci-gate` だけを必須にする。ジョブの追加・削除・改名では ruleset の変更は不要だが、`test.yml` にジョブを追加・改名したら `ci-gate` の `needs` も更新する。漏れは `tests/commands/test-workflow-contracts.sh` が検出する。

`ci-gate` 自体を改名・削除すると、ruleset が有効なリポジトリでは PR を merge できなくなる。変更する場合は先に ruleset を解除する（手順: [Project-local スクリプトの利用ガイド](scripts/guides/project_scripts.md)）。

根拠: `.github/workflows/test.yml`, `components/scripts/require-pr-for-main.sh`, `tests/commands/test-workflow-contracts.sh`

## ローカルでの同等確認

準備済みの環境でリポジトリルートから次を実行すると、`docker-integration` を除く CI の検証グループ（Bash テスト・ShellCheck・VitePress ビルド）を一括検証できる。`docker-integration` は起動中の Docker が必要なため、`bash tests/run-ci.sh docker-integration` で個別に実行する。

```bash
bash tests/run-ci.sh
```

`tests/commands/test-mtg.sh`・`tests/commands/test-coding-guidelines.sh`・`tests/commands/test-close-issue.sh`・`tests/commands/test-new-issue.sh`・`tests/install/test-install.sh`・`tests/scripts/test-rename-thread.sh`・`tests/scripts/test-worktree-status.sh` および pytest（`uv run --locked pytest tests/scripts/`）は CI には未登録であり、ローカル検証で実行する（詳細: `docs/L2_development/test.md`）。

根拠: `tests/run-ci.sh:1-82`, `.github/workflows/test.yml`, `docs/L2_development/test.md`

### 配布先の移行

`install.sh` と共通の `merge-pr.sh` は Python 3 と PyYAML（`python3 -I -c 'import yaml'` で確認）を使う。共通スクリプト更新後は未移行のリポジトリでもゲートなしの merge は停止する。初回の PR 自体にゲートを含めればよい。

- PR ワークフローがない場合は `.github/workflows/ci-gate.yml` を生成する。登録0件なら成功する。テストを追加するときは同じファイルにジョブを作り、すべての ID を `ci-gate.needs` に登録する。成功が1件以上あり、残りが成功またはスキップのときだけ通過する。
- 既存ゲートは上書きしない。PR 用のジョブが複数ファイルに分かれている場合や登録漏れがある場合は停止する。PR 用のジョブを1つのワークフローにまとめ、上記のテンプレートと同様に結果を検査する。`pull_request_target` を含む構成は自動移行の対象外。
- 判定はレビューした head のワークフローを読み、GitHub Actions の同じ PR・head・ワークフローの最新実行と、その最新試行のジョブに照合する。ゲートの判定コード自体の正しさはレビューでも確認する。GitHub の ruleset 設定は変更しない。
