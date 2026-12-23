# インストール

## リポジトリ単位のツールキット

対象 Git リポジトリのルートで実行すると、Claude Code と Codex CLI の両方がセットアップされます。

```bash
/path/to/core-toolkit-for-claude/install.sh
```

`components/` の資産を対象リポジトリの `.claude/` と `.codex/` に symlink し、`AGENTS.md` の管理ブロックを直接更新します（Claude Code v2.1.277 以降のデフォルト設定 `claude-md-or-agents-md`、Codex CLI、Antigravity で共通利用されます）。旧構成（`CLAUDE.md` と `AGENTS.md -> CLAUDE.md` symlink、または管理ブロック付き `CLAUDE.md`）は自動的に `AGENTS.md` へ移行されます。独立した `CLAUDE.md` が残っている場合、Claude Code はデフォルトで `CLAUDE.md` を優先して `AGENTS.md` を無視するため、既存の `CLAUDE.md` は保持しつつ `ACTION REQUIRED` 警告を出力します（`AGENTS.md` への統合・削除、または `@AGENTS.md` のインポートを行ってください）。更新後は対象リポジトリごとに再実行して、エージェントを再起動してください。

## 任意のグローバル components

任意のディレクトリから別のインストーラーを実行します。

```bash
/path/to/core-toolkit-for-claude/install_global.sh
```

Claude Code または Codex CLI から選択します。現在の `components_global/` の対象は status line です。旧 status line のリンク更新にも再実行します。リポジトリ用インストーラーはホーム設定を変更せず、グローバル用インストーラーはリポジトリを変更しません。

旧版のグローバル hook やリンクは自動削除しません。不要な設定を削除する前に内容を確認してください。Codex の hook は `/hooks` で確認・信頼します。

## 必要なもの

Git、選択するエージェント、hook の自動設定に必要な `jq`。GitHub workflow には `gh` の認証が必要です。
