# tests/run-ci.sh

GitHub Actions とローカルの検証入口。引数なし、または `all` で全検証を実行する。GitHub Actions は `approval-hooks`、`installer-tests`、`workflow-tests`、`shellcheck`、`site-build` の各ジョブで対応するグループを指定する。

スクリプトはリポジトリルートを基準とし、VitePress ビルドは `site/` で実行する。準備済みのツールと依存関係を使い、検証コマンドが失敗するとその終了ステータスを返す。

根拠: `tests/run-ci.sh`
