# /git-pr

PR 作成を担うスラッシュコマンド。`commands/*.md` から `/git-pr` として呼び出されます。

セッション temp ディレクトリに呼び出し元（`/task`・`/concept-maker`）と `/docs-sync` が書き出したファイルを参照し、`git push` → `gh pr create` を実行します。

`TEMPLATES_DIR` は `.toolkit/templates` とする。

## 前提ゲート

- main ブランチ以外にいること
- `git log main..HEAD --oneline` の出力が 1 件以上あること（push するコミットが存在すること）
- `/task`・`/work-host` から呼ばれた場合は、push の前に `bash .toolkit/scripts/pending-log.sh check <承認済み repository> "#<N>"`（`/work-host` は固定した資産）を実行し、issue が対策済みとすべき記録に `open` が残っていないことを確認する。親 issue の配送では、親と取り込んだ子の番号をすべて渡す。終了コード 0 以外なら push も PR 作成もせず、終了コードと出力を呼び出し元へ返す（1: `open` の記録が残っている、2: 確認できない）。standalone と `/concept-maker` は対象の issue を持たないため行わない。
- `/task` から呼ばれた場合は、Step 5（`git push`）の直前に `bash .toolkit/scripts/check-delivery-snapshot.sh`を 1 回実行し、連続する Step 5（push）〜Step 6（`gh pr create`）の配送先スナップショットを現在値と機械的に比較する（Step 5 と Step 6 の間に他操作や中断を挟まない。中断・他操作が入った場合のみ Step 6 直前に再実行する）。`OK` 以外（不一致・スナップショットなし・scope 不一致。出力はキー名のみ）は書き込み前に停止し、再承認を求めず呼び出し元へ報告する（`commands/task.md` の「Phase 2 以降・リポジトリ外操作の異常時」節）。standalone と `/concept-maker` から呼ばれた場合は検証の対象となるスナップショットがないため、この比較は行わない。

### `/work-host` から呼ばれた場合

`/task` から呼ばれた場合と同じ契約を適用する。以下のうち1つでも満たせなければ、書き込まずに停止し、`/work-host` へ返す。

- 渡された `SESSION_TMP_DIR` を再利用し、解決し直さない。スクリプトは `/work-host` が固定した資産を使う。
- Step 5 の直前に、固定した `check-delivery-snapshot.sh` を実行し、`OK` を確認する。Step 5 と Step 6 の間に他の操作が入った場合は、Step 6 の直前にも実行する。
- Step 5 は `git push --no-follow-tags --recurse-submodules=no -u <remote> HEAD:refs/heads/<作業ブランチ>` とする。省略形は使わない。
- Step 6 では、承認済みの値を `--repo`・`--base`・`--head` に明示する。
- 以降のレビューと merge は `/work-host` の Phase 3 が担う。

## ワークフロー

### Step 1: セッション temp ディレクトリの特定

呼び出し元（`/task`・`/concept-maker`）から `SESSION_TMP_DIR` を引き継いでいる場合はそのまま再利用し、`session-paths.sh` を再実行しない。未解決（standalone 実行等）の場合のみ以下で解決する（repository 別の絶対パスを 1 行で返す。失敗時は temp ファイルなしとして Step 2 へ進む、issue #316/#515）:

- `bash .toolkit/hooks/lib/session-paths.sh session-tmp-dir`

### Step 2: PR タイトルの準備

- `${SESSION_TMP_DIR}/pr-title.txt` が存在する場合: その内容（1 行）を PR タイトルとして使用する
- 存在しない場合: `git log main...HEAD --oneline` から英語でタイトルを生成する

### Step 3: PR body の準備

- `${SESSION_TMP_DIR}/pr-body.md` が存在する場合: その内容を公開用 PR 本文として使用する（`${SESSION_TMP_DIR}/docs-sync-handoff.md` 等の内部引き継ぎファイルは公開 PR 本文に含めない）
- 存在しない場合:
    - `${TEMPLATES_DIR}/pr.md` が存在する場合: `git diff main...HEAD` の内容をもとにテンプレートを埋めて PR 本文を生成する
    - テンプレートが存在しない場合: `git diff main...HEAD` から最小限の本文を生成する

### Step 4: docs sync 結果の追記

- `/concept-maker` から呼ばれた場合: 常にスキップする（`/docs-sync` を実行しないため、残っているファイルは同じ session の別作業の結果である）
- `${SESSION_TMP_DIR}/pr-docs-sync-result.md` が存在する場合: PR 本文末尾に追記する
- 存在しない場合: スキップ

### Step 5: git push

`/task`・`/concept-maker` から呼ばれた場合は、承認済みの remote、作業ブランチの完全な送信先 ref、およびタグ・サブモジュールを送らない指定を明示する。通常は `git push --no-follow-tags --recurse-submodules=no -u <remote> HEAD:refs/heads/<作業ブランチ>` を用いる。この形で承認済みの範囲を守れない設定（例: mirror）がある場合はその設定下で実行せず、呼び出し元に返す。現ブランチが承認済みのブランチと一致することを確認してから push する。単独で呼び出された場合は以下を使う。

```bash
git push -u origin HEAD
```

### Step 6: PR 作成

- PR タイトル・本文は英語で記述する
- `/task`・`/concept-maker` から呼ばれた場合は、承認済みの repository・base・head をそれぞれ `--repo`・`--base`・`--head` に明示する。head が fork にある場合は承認済みの所有者を含む `owner:branch` を指定する。
- `gh pr create` で PR を ready for review として作成する:

```bash
gh pr create --title "<title>" --body-file - <<'EOF'
[PR 本文]
EOF
```

### Step 7: 結果報告

- PR URL を報告する
- `/git-pr` の責務はここで完結する。以降の review・merge は呼び出し元（`/task-manager` の Phase 3、`/concept-maker` Step 4）が担う。`/git-pr` は PR 作成までで、修正時の再実行（PR の作り直し）もしない
