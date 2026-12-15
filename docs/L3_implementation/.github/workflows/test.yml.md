# .github/workflows/test.yml

`main` への push と pull request でリポジトリの検証を実行する。

- `approval-hooks` は承認、通知、状態管理、配信先の照合、ワークフロー契約を検証する。
- `installer-tests` はリポジトリ用インストーラー、グローバルインストーラー、Codex ステータスラインの設定を検証する。
- `workflow-tests` は ripgrep を導入し、`/work-multi` と `/task-manager` を検証する。
- `site-build` は pull request で Node.js 24 と npm のロックファイルを使って VitePress をビルドする。GitHub Pages への公開は `.github/workflows/deploy.yml` が担当する。

各ジョブの検証ステップは `bash tests/run-ci.sh <group>` を呼ぶ。ripgrep と npm 依存の導入はそれぞれの GitHub Actions ジョブで行う。

## 変更履歴（git log より自動生成）

- b001385 ci(#560): run installer, workflow, and site checks
- a8c8049 fix(#539): delete session approval state only when the workflow reports complete (#540)
- 4129dc8 fix(#537): skip idle_prompt in Notification hooks and align tmux icons with Slack (#538)
- 2173254 feat(#524): run session-state and workflow suites in CI and add concurrent two-repository case (#525)
- 5b02509 test: notify-slack テストを CI に追加し unknown/空白ケースを補完 (#482)
- 5722f08 feat(#271): add deterministic docs-sync CI rule, wire approval hook tests into CI, dedupe work.md investigation text
