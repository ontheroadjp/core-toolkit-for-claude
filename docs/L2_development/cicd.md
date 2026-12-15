# CI/CD

## 対象 workflow

このリポジトリには CI/CD 定義が3件ある。

- `.github/workflows/deploy.yml`（`Deploy VitePress site to GitHub Pages`）: `main` への push と手動実行 (`workflow_dispatch`) で起動し、VitePress site を GitHub Pages へ deploy する。
- `.github/workflows/shellcheck.yml`（`ShellCheck`）: `main` への push と `pull_request` で起動し、`node_modules`・`.git` を除く全 `*.sh` に `shellcheck -x` を実行する。
- `.github/workflows/test.yml`（`Approval Hooks Test`）は `main` への push と pull request で検証を実行する。各ジョブは `tests/run-ci.sh` のグループを指定する。

根拠: `.github/workflows/deploy.yml:1-7`, `.github/workflows/shellcheck.yml:1-16`, `.github/workflows/test.yml`

`test.yml` の `installer-tests` はローカルとグローバルのインストーラー、および Codex ステータスラインを検証する。`workflow-tests` は ripgrep を導入し、`/work-multi` と `/task-manager` を検証する。`site-build` は PR で Node.js 24 と `site/` の npm 依存を準備し、共有の VitePress ビルドを実行する。

## 権限と同時実行制御

`deploy.yml` は GitHub Pages へ公開するため `contents: read`、`pages: write`、`id-token: write` を要求する。concurrency group は `pages` で、進行中の deploy を中断しない設定である。`test.yml` の `installer-tests`、`workflow-tests`、`site-build` は `contents: read` を指定し、checkout の認証情報を保持しない。

根拠: `.github/workflows/deploy.yml:8-15`, `.github/workflows/shellcheck.yml:1-16`, `.github/workflows/test.yml`

## build job

`build` job は `ubuntu-latest` で実行される。手順は checkout、Node.js 24 setup、npm cache 設定、`site/` での `npm ci`、`bash tests/run-ci.sh site-build`、`site/.vitepress/dist` の Pages artifact upload である。

なぜこの構成か: 公開サイトの実体は `site/package.json` が定義する VitePress project であり、lock file は `site/package-lock.json` にある。依存導入と共有スクリプト内のビルドは `site/` で行い、VitePress の build output を Pages artifact として渡す。

根拠: `.github/workflows/deploy.yml:17-42`, `site/package.json:4-14`, `site/package-lock.json:1-13`

## deploy job

`deploy` job は `build` job に依存し、`github-pages` environment へ `actions/deploy-pages@v5` で deploy する。公開 URL は `steps.deployment.outputs.page_url` から environment URL に設定される。

根拠: `.github/workflows/deploy.yml:43-52`

## shellcheck job

`shellcheck` job は `ubuntu-latest` で実行される。checkout 後に `bash tests/run-ci.sh shellcheck` を呼び、共有スクリプトで `node_modules`・`site/node_modules`・`.git` を除いた `*.sh` に `shellcheck -x` を実行する。

根拠: `.github/workflows/shellcheck.yml:8-16`

## approval-hooks job

`approval-hooks` job（`test.yml`）は `ubuntu-latest` で `timeout-minutes: 10` の制限付きで実行される。checkout 後に `bash tests/run-ci.sh approval-hooks` を呼ぶ。スクリプトは `bash tests/hooks/test-approval-hooks.sh` に続けて `bash tests/hooks/test-notify-slack.sh`、`bash tests/hooks/test-tmux-agent-status.sh`、`bash tests/hooks/test-workflow-status.sh`、`bash tests/hooks/test-session-paths.sh`、`bash tests/scripts/test-verify-session-approved.sh`、`bash tests/scripts/test-check-delivery-snapshot.sh`、`bash tests/commands/test-workflow-contracts.sh` を順に実行する。最初のテストは `components/hooks/auto-approve-readonly.sh`・`components/hooks/guard-destructive-cmd.sh`・`components/hooks/cleanup-session.sh` の安全性契約を検証する（詳細: `docs/L2_development/test.md`）。ローカル実測では最初のテストが約4分で完了する。後半の4本はセッション状態（repository 別 session path、検証マーカー、配送先スナップショット）と workflow 契約を検証し、それぞれ数秒で終わる。

根拠: `.github/workflows/test.yml:8-17`, `tests/hooks/test-approval-hooks.sh:1-1163`

## ローカルでの同等確認

準備済みの環境で、リポジトリルートから次を実行する。

```bash
bash tests/run-ci.sh
```

この入口は Bash テスト 13 本、ShellCheck、VitePress ビルドを実行する。ローカルには依存ツールと `site/` の npm 依存を事前に用意する。GitHub Actions では ripgrep と npm 依存の導入を各ジョブの準備ステップで行い、検証ステップで同じスクリプトの該当グループを呼ぶ。

根拠: `tests/run-ci.sh:1-64`、`.github/workflows/test.yml`、`.github/workflows/shellcheck.yml`、`.github/workflows/deploy.yml`

## 未確認事項

`approval-hooks` job は `test-approval-hooks.sh`・`test-notify-slack.sh`・`test-tmux-agent-status.sh`・`test-workflow-status.sh`・`test-session-paths.sh`・`test-verify-session-approved.sh`・`test-check-delivery-snapshot.sh`・`test-workflow-contracts.sh` を実行するが、`tests/commands/test-mtg.sh`・`tests/scripts/`（pytest）は依然として CI に登録されておらずローカル検証のみである。ローカル test 手順は `docs/L2_development/test.md` に分離する。

根拠: `tests/` 実体一覧、`.github/workflows/test.yml`, `.github/workflows/shellcheck.yml:1-16`, `.github/workflows/deploy.yml:1-52`
