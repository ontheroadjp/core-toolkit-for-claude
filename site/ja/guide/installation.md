# インストール

## リポジトリ単位のツールキット

対象 Git リポジトリのルートで次を実行し、Claude Code または Codex CLI を選択します。

```bash
/path/to/core-toolkit-for-claude/install.sh
```

`components/` の資産を対象リポジトリ内の `.claude/` または `.codex/` に symlink し、共通指示を `CLAUDE.md` または `AGENTS.md` の管理ブロックに追加します。既存内容は維持されます。ツールキット更新後は対象リポジトリごとに再実行して旧リンクを更新し、エージェントを再起動してください。

## 任意のグローバル components

任意のディレクトリから別のインストーラーを実行します。

```bash
/path/to/core-toolkit-for-claude/install_global.sh
```

Claude Code、Codex CLI、Agy から選択します。現在の `components_global/` の対象は status line です。旧 status line のリンク更新にも再実行します。リポジトリ用インストーラーはホーム設定を変更せず、グローバル用インストーラーはリポジトリを変更しません。

旧版のグローバル hook やリンクは自動削除しません。不要な設定を削除する前に内容を確認してください。Codex の hook は `/hooks` で確認・信頼します。

## 必要なもの

Git、選択するエージェント、hook の自動設定に必要な `jq`。GitHub workflow には `gh` の認証が必要です。
