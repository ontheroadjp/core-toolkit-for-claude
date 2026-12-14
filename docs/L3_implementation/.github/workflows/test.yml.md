# .github/workflows/test.yml

`main` への push と pull request でリポジトリの検証を実行する。

- `approval-hooks` は承認、通知、状態管理、配信先の照合、ワークフロー契約を検証する。
- `installer-tests` はリポジトリ用インストーラー、グローバルインストーラー、Codex ステータスラインの設定を検証する。
- `workflow-tests` は `/work-multi` と `/task-manager` を検証する。
- `site-build` は pull request で Node.js 24 と npm のロックファイルを使って VitePress をビルドする。GitHub Pages への公開は `.github/workflows/deploy.yml` が担当する。
