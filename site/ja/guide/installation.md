# インストール

## リポジトリ単位のツールキット

対象 Git リポジトリのルートで実行すると、Claude Code と Codex CLI の両方がセットアップされます。

```bash
/path/to/core-toolkit-for-claude/install.sh
```

インストーラーは `components/` の資産を `.claude/` と `.codex/` に symlink します。また、`AGENTS.md` に管理ブロックを追加または更新します。`AGENTS.md` は Claude Code（v2.1.277 以降のデフォルト設定 `claude-md-or-agents-md`）、Codex CLI、Antigravity が共通で読み込みます。ブロックの外側の内容は保持されます。

Claude Code はデフォルトで、両方のファイルがあると `AGENTS.md` ではなく `CLAUDE.md` を読みます。リポジトリに独自の `CLAUDE.md` がある場合、インストーラーはそのファイルを変更せず、`ACTION REQUIRED` 警告を表示します。内容を `AGENTS.md` に統合して `CLAUDE.md` を削除するか、`CLAUDE.md` から `@AGENTS.md` をインポートしてください。`CLAUDE.md` がすでに `@AGENTS.md` をインポートしている場合や、`AGENTS.md` への symlink である場合、警告は表示されません。

ツールキットの更新後は、対象リポジトリごとにインストーラーを再実行し、エージェントを再起動してください。Codex CLI では、登録された hook を `/hooks` で確認して信頼します。

## 任意のグローバル components {#optional-global-components}

任意のディレクトリから別のインストーラーを実行します。

```bash
/path/to/core-toolkit-for-claude/install_global.sh
```

Claude Code または Codex CLI を選択します。`components_global/` の資産でステータスラインを設定します。リポジトリ用インストーラーはグローバル設定を変更せず、グローバル用インストーラーはリポジトリを変更しません。

## Antigravity {#antigravity}

Antigravity（`agy`）でツールキットを使う場合は、先に対象リポジトリで `install.sh` を実行します。その後、自分の端末から Antigravity 用インストーラーを実行します。`--dry-run` は、何も書き込まずに変更予定を表示します。

```bash
/path/to/core-toolkit-for-claude/agy/install_for_agy.sh --dry-run
/path/to/core-toolkit-for-claude/agy/install_for_agy.sh
```

インストーラーはツールキットの skill と hook を `~/.gemini/config/` に登録します。Antigravity CLI のステータスラインが未設定なら、あわせて設定します。他の設定は保持されます。

`agy` で `/skills reload` を実行し、`/skills` と `/hooks` にツールキットの項目が表示されることを確認します。

ツールキットの項目を削除する場合:

```bash
/path/to/core-toolkit-for-claude/agy/install_for_agy.sh --uninstall
```

## 必要なもの

- Git と、使用するエージェント
- `jq`: hook の自動設定、Antigravity 用インストーラー、[`/work` のコンテナ worker](./#container) で使用
- `gh` の認証: GitHub workflow で使用
- Docker: [`/work` のコンテナ worker](./#container)（既定、`--no-container` でホスト実行）で使用
