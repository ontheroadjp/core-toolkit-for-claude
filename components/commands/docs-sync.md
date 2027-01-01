# /docs-sync

git diff main...HEAD を事実とする。以下は docs-sync タスクリストであり、承認済みタスクリストは参照も変更もしない。
## 実行前提ゲート（必須）

### G-0: 実装時の入力検査

1. Phase 3 の修正（`Role: container fix-worker` または `/work-host` の修正）は G-1 へ直行する。その他は、Phase 2 の指定がある場合または `CLAUDE_CODE_KIT_CONTAINER_WORKER=1` の場合だけ次の検査を行う。単独実行はスクリプトの存在確認もせず G-1 へ進む。
2. 検査には呼び出し元の現在の issue 番号 N（数字のみ）と `SESSION_TMP_DIR` を使う。どちらかが不明なら停止する。タイトルから N を推測しない。
3. `bash .claude/scripts/check-docs-sync-inputs.sh "<N>" "<SESSION_TMP_DIR>"` を実行する。Codex CLI・agy は `.codex/scripts/`、`/work-host` は固定した `<TOOLKIT>/scripts/` を使う。
4. スクリプト欠落時は停止し、利用先で `install.sh` を再実行するよう案内する。固定資産の欠損は `/work-host` の「固定した資産が壊れている場合」にも従う。非ゼロ終了時は診断をそのまま示して停止する。入力を補った後は G-0 から再実行する。

### G-1: docs/.ai/repo.profile.json の存在確認
- 不在なら同期不能として終了する。

### G-2: docs/ の存在確認
- 不在なら同期不能として終了する。

### G-3: main ブランチ以外にいること
- main にいる場合: 作業対象ブランチへ checkout することを促して終了する

---

## ワークフロー

### Phase 1: 変更の把握

#### Step 1. 変更ファイル一覧の取得（全量 diff は取得しない）
- `git diff main...HEAD --name-only` で変更ファイル一覧のみを取得する
- 差分取得不能な場合: /init-git を促して終了する
- この時点では詳細差分は取得しない

#### Step 2. セッション temp からの補助情報取得

呼び出し元（`/task`）から `SESSION_TMP_DIR` を引き継いでいる場合はそのまま再利用し、`session-paths.sh` を再実行しない。未解決（standalone 実行等）の場合のみ以下で解決する（repository 別の絶対パスを 1 行で返す。repo 外で exit 1 ならスキップ、issue #316/#515）:
- Claude Code: `bash .claude/hooks/lib/session-paths.sh session-tmp-dir`
- Codex CLI: `bash .codex/hooks/lib/session-paths.sh session-tmp-dir`

- `${SESSION_TMP_DIR}/docs-sync-handoff.md` が存在する場合:
    - `## Handoff Notes for /docs-sync` の各フィールド（`Design intent / background`・`Side effects not visible in git diff`・`Potential misreads by docs-sync`・`Specific docs sections to update`）を読み取る
    - Specific docs sections to update は設計判断の参照位置の補助に限る。
- ファイルが存在しない場合: G-0 の検査対象なら停止する。単独実行・修正時は git diff のみで判断する。
- `docs-sync-handoff.md` の内容と git diff が矛盾する場合は常に git diff を優先する

#### Step 3. 関係ファイルの絞り込みとピンポイント diff 取得
- 既に読み込み済みの `docs/.ai/repo.profile.json`（`/work` からの引き継ぎや、container worker を含む `/task` の同じ会話での既読）がある場合はそれを再利用して `generated_paths` を確認し、再読込しない（未読込の場合のみ Read する）。未設定または空配列なら Step 1 の全件一覧を使い、以下の Python 処理は実行しない。宣言が空でない配列の場合だけ、次の照合処理を実行する。空でない文字列の配列以外の値は設定の誤りとして報告し、同期を停止する。
- 照合処理はリポジトリルートで実行し、一致するパスを除いた一覧を NUL 区切りで返す。glob は大文字・小文字を区別してリポジトリルート相対パス全体に照合し、`*` は `/` にも一致する。

    ```bash
    python3 - <<'PY'
    import json
    import os
    import subprocess
    import sys
    from fnmatch import fnmatchcase
    from pathlib import Path

    profile = json.loads(Path("docs/.ai/repo.profile.json").read_text(encoding="utf-8"))
    patterns = profile.get("generated_paths", [])
    if not isinstance(patterns, list) or any(
        not isinstance(pattern, str) or not pattern for pattern in patterns
    ):
        sys.exit("generated_paths must be an array of non-empty glob strings")

    changed_paths = subprocess.check_output(
        ["git", "diff", "main...HEAD", "--name-only", "-z"]
    )
    for path in changed_paths.split(b"\0")[:-1]:
        if not any(fnmatchcase(os.fsdecode(path), pattern) for pattern in patterns):
            sys.stdout.buffer.write(path + b"\0")
    PY
    ```

- Step 1 のファイル一覧と Step 2 の引き継ぎ事項をもとに、docs および README.md の更新に関係するファイルを絞り込む
- 以下は除外する（差分を取得しない）:
    - テストファイル（`*.test.*` `*.spec.*` `__tests__/` 等）
    - ロックファイル（`package-lock.json` `yarn.lock` `pnpm-lock.yaml` 等）
    - `generated_paths` に一致したファイルと、従来の自動生成ファイル（`*.generated.*` `dist/` `build/` 等）
- 絞り込んだファイルのみ個別に差分を取得する:
    ```bash
    git diff main...HEAD -- path/to/relevant/file
    ```

### Phase 2: 更新判定

`/task` と同じ会話で既に読んだ範囲は再利用する。AGENTS.md の保存基準に従い、次だけを判定する。変更規模による再構築は行わない。旧文書は同期せず /rebuild-docs を案内する。

- コードから読み取れない横断的な設計判断や外部制約、却下案、手動セットアップが新たに確定した場合だけ、`docs/design_decisions.md` に理由と根拠を追記する。必要時のみ作成し、重複を避け、置き換えた判断を明示する。実装説明やログは書かない。
- 人間向け導入情報が古くなる場合だけ root README.md を修正する。
- 実行定義・生成先・調査起点の変更時だけ profile を commands、primary_docs.investigation（docs/design_decisions.md）、根拠のある任意の generated_paths に同期する。資産一覧は作らない。
- L0 候補は Phase 3 Step 2 で判定する。意味が一意に決まらない場合だけ確認し、推測で書かない。

### Phase 3: 最小更新

#### Step 1
上記の必要な差分だけを反映する。新たな判断がなく README・profile・候補にも変更がなければ、ファイル変更もコミットせず Step 3 で `Updated files: none` を報告する。

#### Step 2: L0 昇格候補の検知と重複・陳腐化整理（L0 ファイル自体は変更しない）

差分と新たな判断から、プロジェクトの目的や方針に関わる候補を抽出する。

あわせて既存の `docs/.ai/l0_candidates.md` が存在する場合、**重複排除・陳腐化整理（deduplication / supersession pruning）** を行う:
- すでに `docs/L0_concept/` に反映済みの候補、後続の変更で置き換わった（superseded）候補、または同一トピックの重複候補を既存キューから削除・統合する
- 新規候補が既存エントリまたは `docs/L0_concept/` と重複する場合は追記しない
- 整理の結果キューが空になった場合は `docs/.ai/l0_candidates.md` 自体を削除する

新規の昇格候補がある場合:
- `docs/.ai/l0_candidates.md` が存在しない場合は新規作成する（ヘッダーのみの空ファイルは事前生成しない。最初の候補追加時に作成する）
- 1 候補につき1行で追記する: `- <根拠ファイルパス>:<行範囲> — <一行要約> (issue #<関連issue番号>)`
- **`docs/L0_concept/concept.md`・`policy.md` には一切書き込まない。** このステップの唯一の出力はキューの追記・整理であり、L0 への昇格判断・追記は `/concept-maker` がユーザー承認を経て行う

新規候補も既存キューの整理対象もない場合はこのステップをスキップする。この処理はキューの管理のみであり L0 を直接変更しないため、Phase 2 の「確認不要/確認必要」分類の対象外（常に確認不要相当）として扱う。

#### Step 3: コミットと結果書き出し

**docs 変更があった場合:**
- 未コミットの docs 変更が残っていれば、変更ファイルを個別に `git add` し、`git commit -m "docs: sync documentation"` を実行する。すべてコミット済みなら何もしない

**セッション temp への書き出し（常に実行）:**

Phase 1 Step 2 で取得・引き継ぎ済みの `SESSION_TMP_DIR` をそのまま再利用する（未取得の場合のみ `session-paths.sh session-tmp-dir` で解決）。

`${SESSION_TMP_DIR}` が特定できた場合: `${SESSION_TMP_DIR}/pr-docs-sync-result.md` を書き出す:

```
## Docs Sync Result
- Updated files: [list、または "none"]
- Basis: git diff main...HEAD adopted as fact, docs-sync-handoff.md referenced as supplement
```

---

### Phase 4: 最終報告

A. 更新した docs ファイル一覧と更新内容サマリ（更新なしの場合はその旨）
B. `docs/.ai/l0_candidates.md` が存在し中身が空でない場合: 「N件の L0 昇格候補があります。`/concept-maker` を実行してください」と案内する（`/concept-maker` をこのフローから自動実行しない）
C. 次のステップ: `/git-pr` が自動実行される（または手動で `/git-pr` を実行する）

---

## 注意事項
- git diff を「事実」、`docs-sync-handoff.md` を「補助」として扱う。矛盾時は git diff を優先する
- push・PR 作成を行わない（`/git-pr` が担う）
