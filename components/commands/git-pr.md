# /git-pr

PR 作成を担うスラッシュコマンド。`commands/*.md` から `/git-pr` として呼び出されます。

セッション temp ディレクトリに `/task` と `/docs-sync` が書き出したファイルを参照し、`git push` → `gh pr create` を実行します。

template 参照時の `TEMPLATES_DIR` は実行 agent に応じて決定する:
- Claude Code: `.claude/templates`
- Codex CLI: `.codex/templates`

## 前提ゲート

- main ブランチ以外にいること
- `git log main..HEAD --oneline` の出力が 1 件以上あること（push するコミットが存在すること）
- `/task` から呼ばれた場合は、push（Step 5）と `gh pr create`（Step 6）の直前に、`bash .claude/scripts/check-delivery-snapshot.sh`（Codex CLI は `.codex/scripts/...`）を実行して配送先スナップショットと現在値を機械的に比較する。`OK` 以外（不一致・スナップショットなし・scope 不一致。出力はキー名のみ）は書き込み前に停止し、再承認を求めず呼び出し元へ報告する（`commands/task.md` の「Phase 2 以降・リポジトリ外操作の異常時」節）。standalone で呼ばれた場合は検証の対象となるスナップショットがないため、この比較は行わない。

## ワークフロー

### Step 1: セッション temp ディレクトリの特定

`hooks/lib/session-paths.sh` が `hooks/lib/session-id.sh` の `session_id_resolve` を再利用して1行で絶対パスを返す（brace expansion や代入への command substitution をコマンド自体に含めないことで worktree 隔離セッションでの harness 拒否を避ける、issue #316）:

- Claude Code: `bash .claude/hooks/lib/session-paths.sh session-tmp-dir`
- Codex CLI: `bash .codex/hooks/lib/session-paths.sh session-tmp-dir`
- 注: session-approved / session tmp は repository 別（`sessions/<sid>/<repo-key>/`）。repository root から実行する。repository を解決できない場合は exit 1 となるため、session-approved / session tmp を使う処理はスキップする（issue #515）

出力された1行の絶対パスを以降 `SESSION_TMP_DIR` として扱う。

- コマンドが失敗した場合（セッション ID が特定できない場合）: temp ファイルなしとして Step 2 へ進む

### Step 2: PR タイトルの準備

- `${SESSION_TMP_DIR}/pr-title.txt` が存在する場合: その内容（1 行）を PR タイトルとして使用する
- 存在しない場合: `git log main...HEAD --oneline` から英語でタイトルを生成する

### Step 3: PR body の準備

- `${SESSION_TMP_DIR}/pr-body.md` が存在する場合: その内容を PR 本文として使用する
- 存在しない場合:
    - `${TEMPLATES_DIR}/pr.md` が存在する場合: `git diff main...HEAD` の内容をもとにテンプレートを埋めて PR 本文を生成する
    - テンプレートが存在しない場合: `git diff main...HEAD` から最小限の本文を生成する

### Step 4: docs sync 結果の追記

- `${SESSION_TMP_DIR}/pr-docs-sync-result.md` が存在する場合: PR 本文末尾に追記する
- 存在しない場合: スキップ

### Step 5: git push

`/task` から呼ばれた場合は、承認済みの remote、作業ブランチの完全な送信先 ref、および承認されたタグ・サブモジュールの扱いを明示する。通常は `git push --no-follow-tags --recurse-submodules=no -u <remote> HEAD:refs/heads/<作業ブランチ>` を用いる。この形で承認済みの範囲を守れない設定（例: mirror）がある場合はその設定下で実行せず、呼び出し元に返す。現ブランチが承認済みのブランチと一致することを確認してから push する。単独で呼び出された場合は以下を使う。

```bash
git push -u origin HEAD
```

### Step 6: PR 作成

- PR タイトル・本文は英語で記述する
- `/task` から呼ばれた場合は、承認済みの repository・base・head をそれぞれ `--repo`・`--base`・`--head` に明示する。head が fork にある場合は承認済みの所有者を含む `owner:branch` を指定する。
- `gh pr create` で PR を ready for review として作成する:

```bash
gh pr create --title "<title>" --body-file - <<'EOF'
[PR 本文]
EOF
```

### Step 7: 結果報告

- PR URL を報告する
- `/git-pr` の責務はここで完結する。以降の review・merge は呼び出し元の親エージェント（`/task` Phase 3）が担う。`/git-pr` は PR 作成までで、修正時の再実行（PR の作り直し）もしない
