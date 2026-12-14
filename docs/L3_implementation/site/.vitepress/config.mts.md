# site/.vitepress/config.mts

GitHub Pages 用の VitePress サイトを構成する。base はリポジトリの公開パスに合わせ、英語、日本語、中国語簡体字のナビゲーションとサイドバーをロケールごとに定義する。

プロジェクト名をサイトタイトルに使い、サイトの説明には Claude Code と Codex CLI の両方を記載する。各言語のトップページは同じ4区分からガイドに案内する。ホスティング先への配信は `.github/workflows/deploy.yml` が担当する。

根拠: `site/.vitepress/config.mts:1-19`, `site/index.md:1-40`, `.github/workflows/deploy.yml:1-53`
