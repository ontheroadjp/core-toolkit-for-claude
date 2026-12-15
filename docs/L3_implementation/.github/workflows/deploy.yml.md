# .github/workflows/deploy.yml

`main` への push と手動実行で VitePress サイトを GitHub Pages に公開する。build ジョブは Node.js 24 と npm 依存を準備し、`bash tests/run-ci.sh site-build` でサイトをビルドして Pages artifact をアップロードする。deploy ジョブは build の完了後に公開する。

根拠: `.github/workflows/deploy.yml`
