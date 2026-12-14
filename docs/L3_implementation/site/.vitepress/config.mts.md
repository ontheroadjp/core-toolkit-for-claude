# site/.vitepress/config.mts

GitHub Pages 用の VitePress サイトを構成する。base はリポジトリの公開パスに合わせ、英語、日本語、中国語簡体字のナビゲーションとサイドバーをロケールごとに定義する。

プロジェクト名をサイトタイトルに使い、サイトの説明には Claude Code と Codex CLI の両方を記載する。各言語のトップページは同じ4区分からガイドに案内する。ホスティング先への配信は `.github/workflows/deploy.yml` が担当する。

根拠: `site/.vitepress/config.mts:1-19`, `site/index.md:1-40`, `.github/workflows/deploy.yml:1-53`

## 変更履歴（git log より自動生成）

- 56f9b27 docs(#562): refresh the GitHub Pages toolkit overview
- e0c41ff feat(#111): add Japanese and Simplified Chinese localization to VitePress site
- 8f0e539 fix: add base path for GitHub Pages subpath deployment
- 57b8998 feat(#106): add VitePress docs site with GitHub Actions deploy
