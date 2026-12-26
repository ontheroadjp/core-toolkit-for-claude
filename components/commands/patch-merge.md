# /patch-merge

小さく安全な変更の PR を、AI レビューなしで CI 成功後に squash merge する command です。通常は `commands/patch.md` から呼ばれます。PR 番号・URL を指定した単独実行もできます。

```text
/patch-merge #123
/patch-merge https://github.com/<owner>/<repo>/pull/123
```

この command は次の2つの正本です。

- merge 経路の判定（下記「main 版スクリプトの取り出し」と `select-patch-merge-path.sh`）
- CI 待機・squash merge・ローカル `main` 同期・merge 済みブランチの削除（下記「共通の merge 手順」と `merge-pr.sh`）。`commands/review-merge.md` と `commands/concept-maker.md` も同じ手順を使う

## 禁止事項

- ソースコードの編集・commit・push・PR の作り直し・force push・stash の操作をしない。
- 作業ブランチは「共通の merge 手順」のスクリプト以外で削除しない。強制削除はしない。
- branch protection を回避しない。conflict を自動解決しない。
- 判定が `patch-merge` でない PR を、この command で merge しない。

## main 版スクリプトの取り出し

判定と merge のスクリプトは、作業ツリーのものではなく toolkit の `origin/main` にあるものを実行する。toolkit 自身を変更する場合、インストール済みの symlink は作業ブランチの内容を指すため、そのまま実行すると変更自身が判定規則や merge 条件を書き換えられる。

1. 対象リポジトリで `git fetch origin main` を実行する。
2. `readlink -f .claude/scripts/check-delivery-snapshot.sh`（Codex CLI は `.codex/scripts/...`）の出力から、末尾の `/components/scripts/check-delivery-snapshot.sh` を除いたパスを `<toolkit_root>` とする。
3. `SESSION_TMP_DIR` を使う（未解決なら `hooks/lib/session-paths.sh session-tmp-dir` で解決し、resolve-then-embed で `mkdir -p` する）。必要なスクリプトだけを取り出す。
    ```bash
    git -C "<toolkit_root>" show origin/main:components/scripts/select-patch-merge-path.sh > "<SESSION_TMP_DIR>/select-patch-merge-path.sh"
    git -C "<toolkit_root>" show origin/main:components/scripts/merge-pr.sh > "<SESSION_TMP_DIR>/merge-pr.sh"
    ```
4. `git show` が失敗した場合、取り出したファイルは実行しない。作業ツリー版で代用もしない。判定スクリプトなら結果を `review-merge` とみなし、merge スクリプトなら `status: stopped` とする。

## 経路の判定

対象リポジトリのルートで実行する。引数を省略すると現在の `HEAD` を判定する。

```bash
bash "<SESSION_TMP_DIR>/select-patch-merge-path.sh" <head SHA>
```

| `path` | 意味 |
|---|---|
| `patch-merge` | 3ファイル以内かつ追加・削除の合計が30行以内で、保護対象（hooks・guard scripts・CI・テスト・依存とビルドの定義・エージェント設定と workflow 定義・L0 など）に触れない |
| `review-merge` | 上記以外。`/review-merge` の approve が必要 |
| `task` | L0 以外の `docs/` を変更している。`/patch` の対象外 |

終了コードが0以外、出力なし、上記以外の値は `review-merge` とみなす。上限と保護対象の正本はスクリプトであり、AI の判断で結果を読み替えない。

## 共通の merge 手順

呼び出し元は、merge してよいという判断（判定結果 `patch-merge`、レビューの approve、または L0 文言のユーザー承認）を済ませてから実行する。スクリプトはこの判断を確認しない。

```bash
bash "<SESSION_TMP_DIR>/merge-pr.sh" --pr <完全な PR URL> --head <merge してよいと判断した full SHA>
```

| 出力 | 対応 |
|---|---|
| `status=merged` | 完了。`ci`・`merge_commit`・`local_main`・`branch_cleanup` を報告する |
| `status=ci_failed` | merge されていない。失敗した check 名を呼び出し元へ返す |
| `status=pending` | CI が未完了。同じコマンドを再実行する。4回続けて `pending` なら `stopped` として扱う |
| `status=unconfirmed` | merge 済みの可能性がある。同じコマンドを再実行する。4回続くか、再実行が PR を読めずに止まったら、`stopped`・`stop_reason: merge 結果未確認` として返す。「未 merge」と報告しない |
| `status=stopped`・出力なし・その他の終了コード | merge されていない。`reason` を返す |

- 1回の実行は最長で約9分待つ。前景実行の時間制限が短い環境では、制限を延ばすか background で実行する。
- 失敗・キャンセル・未完了の check があれば merge しない。スキップされた check は失敗と扱わないが、成功した check が1件以上必要である。
- ワークフローがあるのに check が0件のままなら merge しない。
- `local_main=unsynced` は「merge 済み・ローカル main 未同期」と報告し、`git checkout main && git pull --ff-only origin main` を案内する。merge の結果は変えない。`fetched` は worktree のため fetch だけ行ったことを示す。
- merge 後、その PR の作業ブランチだけをローカル（`git branch -d`）、リモートの順に削除する。ローカルとリモートの先端が merge した head と一致しない場合や、`-d` が拒否された場合（worktree で使用中、upstream なしなど）は削除しない。
- `branch_cleanup=kept: <理由>` は merge の結果を変えない。理由と、残ったブランチの手動手順を報告する: 未 push のコミットや使用中の worktree がないことを確認し、`git branch -d <branch>`、`git push origin --delete <branch>` の順に実行する。`-d` が拒否される場合は、強制せずユーザーの判断に委ねる。

### CI がないリポジトリ

ワークフローも check もない場合だけ、ローカル検証で代替できる。

1. `docs/.ai/repo.profile.json` の `commands["test:ci"]`、なければ test コマンドを、対象の head を checkout した clean な状態で実行する。
2. 全て成功したら `--local-validation <head SHA>` を付けて共通手順を実行する。失敗したら `status: ci_failed` とする。
3. テストコマンドもない場合、`/patch-merge` は merge せず `status: review_required` を返す。`/review-merge` は approve 後に `--validation-unavailable` を付けて実行し、「検証手段なし」と記録する。`/concept-maker` もユーザーの文言承認後に同じ指定と記録を行う。

このオプションは、CI があるリポジトリでは効果を持たない。

## ワークフロー

### 入力と出力

```text
caller_mode: standalone | patch
pr: <#N | N | 完全な PR URL>     # patch では完全な PR URL
```

```text
status: merged | review_required | ci_failed | stopped
pr_url:
head_sha:
merge_result: <ci・merge commit SHA・ローカル main の状態・branch_cleanup（kept なら理由と手動手順） | none>
stop_reason: <未 merge の理由 | none>
log_events: <ミス・想定外の停止 | none>
```

### Step 1: PR の確認

1. `gh pr view <PR> --json url,state,isDraft,baseRefName,headRefName,headRefOid,isCrossRepository` を取得する。OPEN の Ready PR で、base が `main`、fork でないことを確認する。満たさなければ `stopped` とする。
2. `standalone` では、URL の owner/repo が現リポジトリと一致し、`git status --porcelain` が空であることも確認する。明示的な呼び出しを squash merge の承認とみなし、「判定が `patch-merge` で CI が成功すれば merge する」と1行で宣言する。
3. `git fetch origin <headRefName>` を実行し、`headRefOid` を `<head SHA>` として固定する。

### Step 2: 判定

`<head SHA>` を引数に「経路の判定」を実行する。`patch.md` で判定済みでも、push した SHA に対して必ず実行する。`patch-merge` 以外なら merge せず `status: review_required`（`stop_reason` に判定結果の `reason`）を返す。

### Step 3: merge

「共通の merge 手順」を `<head SHA>` で実行し、結果を返す。`standalone` では同じ内容を最終報告にする。issue の close は行わない。

ミスや想定外の停止は `commands/work.md` の「ミス・停止ログへの自動追記（共有契約）」に従う。この command はファイルへ追記せず、`log_events` で返す。
