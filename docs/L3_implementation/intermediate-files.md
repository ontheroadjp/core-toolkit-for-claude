# 生成される中間ファイルとその削除

セッション中に生成される中間ファイルの保存場所・作成タイミング・削除担当をまとめる。

---

## セッション状態ファイル

### `session-approved`・検証マーカー・配送先スナップショット

**パス（repository 別 `<repo-key>` 配下）:**
```text
${XDG_STATE_HOME:-~/.local/state}/claude-code-kit/sessions/<session-id>/<repo-key>/
├── session-approved
├── session-approved.verified
├── session-approved.verified.delivery-snapshot
├── session-approved.released       # release 実行後に生成
└── session-approved.amend-log      # amend 実行時に追記
```

**作成:** `/task` Phase 1 Step 2（ユーザーがプランを承認し、`verify-session-approved.sh` が `${SESSION_TMP_DIR}/approved-scope.txt` を検証・生成したタイミング）。
**ガード解除:** `/task-manager` が承認後の worker を再開する前（`/work-host` では Phase 2 の開始時）に実行する `verify-session-approved.sh release` が `session-approved.verified` のみを削除し、`.released` を残す（`delivery-snapshot` は Phase 2〜3 のリモート書き込み直前検証のため保持）。
**削除:**
- `components/hooks/cleanup-session.sh`（Stop hook）— 応答が `[workflow-status:complete]` で終わり実行中の subagent がいないターンの終了時だけ `sessions/<session-id>/` 配下を再帰削除する（issue #539。それ以外の Stop では残す）。

`components/commands/work.md` は `session-approved` を削除・空書き込みしない。Stop hook が前回の workflow 完了時に削除した absent 状態を維持し、次の実承認内容を初回 write として扱わせるためである（issue #261）。

**目的:** `auto-approve-readonly.sh` は `session-approved.verified` が有効な間だけ `session-approved` を参照して Phase 1 Step 3 の承認済みスコープ内操作を自動許可する。`check-delivery-snapshot.sh` は `delivery-snapshot` を用いてリモート書き込み直前に配送先変更を検出する。`container-worker.sh` の `start --approved` と `resume --approved` も、`--scope` を通じて承認記録の確認に使う。

### コンテナ worker の実行ログ

**パス:** `${XDG_STATE_HOME:-~/.local/state}/claude-code-kit/container-worker/runs.jsonl`（`CLAUDE_CODE_KIT_WORKER_LOG` で変更できる）
**作成:** `container-worker.sh` の `start`・`resume`・`review` の終了時に1行ずつ追記する。
**削除:** 自動では削除しない。セッションをまたいで集計するため、Stop hook の削除対象（`sessions/` 配下）の外に置く。
**目的:** `scripts/analyze_worker_friction.py` が、結果と所要時間の集計に使う。

### 取り込み前のミス・停止の記録（pending）

**パス:** `<git-common-dir>/claude-code-kit/pending-logs/`
```text
├── new/<kind>-<id>.md                          # どのブランチにもまだ取り込まれていない記録（最終行は保存した作業）
├── claimed/<エンコードしたブランチ名>/<kind>-<id>.md   # そのブランチが取り込んだ記録
├── issue-pr/<kind>-<id>                        # 後から補った issue_pr（記録本体より優先）
├── origin/<kind>-<id>                          # 引き継いだ作業ブランチ（記録の最終行より優先）
├── lock                                        # 操作を1つずつ行うためのロック
└── tmp/                                        # 原子的に書くための作業場所
```
**作成:** `pending-log.sh add`（ミス・停止に気付いた時点）。取り込みと番号の補完は `absorb` と `link` が行う。
**削除:** `pending-log.sh absorb` が、同じ見出しと `issue_pr:` の記録が `origin/main` にあることを確認してから消す。PR 番号のない記録は、番号の補完を待つためしばらく残す。Stop hook・`git worktree remove`・`git gc` では消えない。
**目的:** コミットできない場面の記録を失わず、次の PR に合流させる。共有 Git ディレクトリに置くため、全 worktree から同じ記録が見える。

---

## SESSION_TMP_DIR（AI agent セッション I/O 領域）

AI agent がセッション内で自由に読み書きできる汎用ディレクトリ。`session-approved` に関係なく、自セッションの `SESSION_TMP_DIR` 配下への Write / Edit は `auto-approve-readonly.sh` が常に自動承認する。

### パス

```text
/tmp/claude-code-kit/<session-id>/<repo-key>/
```

パス解決は `components/hooks/lib/session-paths.sh session-tmp-dir` が担う（内部で `components/hooks/lib/session-id.sh` の `session_id_resolve` と `session_repo_key_resolve` を再利用）。`work-dir.txt` が指す linked worktree の中では、`<repo-key>` は main checkout のものになる（規則は `docs/L3_implementation/specification_summary.md` の `session-paths.sh` の節を参照）。親のシェルにセッション ID がない場合は、`/work` が決めた `CLAUDE_CODE_KIT_SESSION_ID` を使う。それもなければ失敗する。コンテナ worker の `<session-id>` は常に `container-worker` で、`TMPDIR` も同じパスを指す。このディレクトリはコンテナ内にあり、実行の終了とともに消える。

### 主な中間ファイル

| ファイル | 作成 | 参照 |
|---|---|---|
| `approved-scope.txt` | `/task` Phase 1 Step 2 | `verify-session-approved.sh`、`check-delivery-snapshot.sh` |
| `pr-title.txt` | `/task` Phase 2 Step 1 / `/concept-maker` Step 4 | `/git-pr` |
| `pr-body.md` | 同上 | `/git-pr` |
| `docs-sync-handoff.md` | `/task` Phase 2 Step 1 | `/docs-sync` |
| `pr-docs-sync-result.md` | `/docs-sync` Phase 3 | `/git-pr`（`/concept-maker` からの呼び出しでは参照しない） |
| `pr-view.full.json` | `/review-merge` Step 2 | `/review-merge`（`review/pr-view.json` の作成元） |
| `review/` | `/review-merge` Step 2（原則の記録を除いた `pr-view.json`、プライマリレビュアー用の差分・CI 結果、再レビュー時の `previous-review.md`・`fix-diff.patch`） | プライマリレビュアー・サブエージェント（コンテナには読み取り専用でマウント） |
| `pr-comments.json` | `/review-merge` Step 2（投稿前の PR コメント） | `/review-merge`（`review/previous-review.md` の作成元。リトライ時は、投稿前からあったコメントの判別） |
| `review-result.md` | `/review-merge` Step 2（結果コメントの本文） | `gh pr comment` |
| `posted-comments.json` | `/review-merge` Step 2（投稿のリトライ時の PR コメント） | `/review-merge`（今回の投稿が届いたかの確認） |
| `review-prompt.md` | `/review-merge` Step 2（レビュアーへの指示） | `container-worker.sh review`、ホスト実行の `agy` |
| `review/principles/` | `/review-merge` Step 2（プライマリレビュアーを使う場合。インストール済みの原則の実体コピー） | プライマリレビュアー |
| `merge-pr.sh` | `/review-merge` の「main 版スクリプトの取り出し」 | `/review-merge`・`/concept-maker` |
| `take-sub-issue.sh` | `task-manager-parent.md` の「取り込み」（同ファイルのコードブロックの写し） | 親 issue の経路（子のブランチを親ブランチへ1コミットで取り込む） |
| `work-host/<commit>/components/` | `/work-host` Phase 0（toolkit の `origin/main` から取り出した資産。書き込み権限を外す） | `/work-host` の全工程（仕様・スクリプト・テンプレート・原則） |
| `worktree-untracked-symlinks.txt` | `link-worktree-untracked.sh` | `worktree-status.sh` |
| `work-dir.txt` | `/work-multi` Step 0.3（必要時） | `verify-session-approved.sh`・`check-delivery-snapshot.sh`・`merge-pr.sh`・`worktree-status.sh`・`link-worktree-untracked.sh`・`container-worker.sh`・`pending-log.sh`・`/work`（対象ディレクトリ解決）、`session-paths.sh`・`auto-approve-readonly.sh`（`<repo-key>` の解決） |

`/work-host` は、承認範囲、PR 文面、docs-sync の引き継ぎ、PR の情報（`pr-view.full.json`・`pr-comments.json`）、`review/`、`review-result.md` を、表と同じ名前で自分で作る。原則は固定した資産を直接読ませるため、`review/principles/` と `merge-pr.sh` のコピーは作らない。

### 削除

**OS の自然消去に委ねる（Stop hook では削除しない）。**

Stop hook はターン終了ごとに発火する。`/task` → `/docs-sync` → `/git-pr` のスキル連鎖中にも発火するため、Stop hook が `/tmp` を削除すると次のスキルがファイルを参照できなくなる。この問題を避けるため Stop hook からの削除処理を外している（PR #169）。

---

## AI agent 一時ファイルのベストプラクティス

### Claude Code のセキュリティチェックが引っかかるパターン

1. **`python3 -c` 内での `subprocess.run()`**: 「コードがコードを起動する」パターンとして確認プロンプトが出る。
2. **`gh --body` に `\n#` を含む**: シェル引数検証で確認プロンプトが出る。

### 対処法: `SESSION_TMP_DIR` にファイルとして書き出して実行

```bash
cat > /tmp/claude-code-kit/${SESSION_ID}/${REPO_KEY}/comment.md << 'EOF'
...
EOF
gh issue comment 123 --body-file /tmp/claude-code-kit/${SESSION_ID}/${REPO_KEY}/comment.md
```

根拠: `components/hooks/cleanup-session.sh:1-52`, `components/hooks/lib/session-id.sh:1-123`, `components/hooks/lib/session-paths.sh:1-86`, `components/scripts/verify-session-approved.sh:1-284`, `components/scripts/pending-log.sh`, `components/commands/task.md`, `components/commands/docs-sync.md`, `components/commands/git-pr.md`, `components/commands/review-merge.md`, `components/commands/work-host.md`
