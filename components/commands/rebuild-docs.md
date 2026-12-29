# /rebuild-docs

肥大化・陳腐化・構造崩れが生じたリポジトリの `docs/`・運用ログ・`AGENTS.md` を、実態診断とユーザー承認を経て整理（リセット）し、最新の SSOT 所有マトリクスと `docs/` 純度ルールに沿って再正規化するスタンドアロンコマンドです。

- `/work`・`/task`・`/docs-sync` とは独立したスタンドアロン入口です
- **既存の `docs/L0_concept/`（L0）は一切変更しない**（削除・編集・移動のいずれも禁止。L0 への追記は `/concept-maker` 経由のみ）
- **ユーザー承認前のファイル変更・削除・移動・ブランチ作成は禁止**（Phase 1 の read-only 診断 → Phase 2 の明示承認を経てから Phase 3 を実行する）
- **ドキュメント再構築の仕様は複製しない**。整理後の再正規化・整合性検証・`docs/.ai/repo.profile.json`・`README.md`・`AGENTS.md` 更新は `commands/init-docs.md` の **documentation-only mode** へ委譲する
- 肥大化のパターンはリポジトリごとに異なるため、固定パス決め打ちで削除せず、必ずリポジトリ実体の観測に基づいて整理対象を特定する

---

## 実行前提ゲート（必須）

### G-1: git リポジトリであること
- `.git/` が存在すること
- 存在しない場合: 理由を報告して終了する

### G-2: ブランチと作業ツリーの状態確認
- 現在ブランチが `main` であること
  - `main` でない場合: 現在のブランチを報告し、`main` へ切り替えてから再実行するよう促して終了する
- `git status --porcelain` が空であること
  - 未コミット変更がある場合: 破壊的操作は行わず、ユーザーに扱いの選択を求める（`git stash push -m "rebuild-docs: auto stash"` で退避 / 中断）

### G-3: 作業ブランチの作成
Phase 1 の診断後、Phase 3 でファイルを変更する前に専用ブランチを作成する（Phase 1〜2 は read-only のため、承認前にブランチや作業ツリーを変更しない）。

```bash
git checkout -b docs/rebuild-docs-<YYYYMMDD>-<HHMMSS>
```

`<YYYYMMDD>-<HHMMSS>` は実行時の日付・時刻（例: `docs/rebuild-docs-20260526-143025`）。同名ブランチが既に存在する場合は、継続利用か別名ブランチ作成かをユーザーに確認する。

---

## ワークフロー

### Phase 1: 現状診断（read-only インベントリ）

ファイル編集・削除・移動を一切行わず、リポジトリの実態を観測して整理対象を分類する。

1. **L0 保護対象の確認**
   - `docs/L0_concept/` 配下のファイルを確認し、すべて変更対象外（不変）として記録する
2. **ファイル単位の L3 doc の検出**
   - `docs/L3_implementation/` 配下を走査し、実装ファイルに 1 対 1 対応するファイル単位の L3 doc（`<source-path>.md` 等）を削除候補として列挙する
   - `docs/L3_implementation/specification_summary.md` および必要最小限のトピック別 L3 doc（横断設計仕様など）は残存候補として区別する
3. **冗長・重複・孤立 doc の検出**
   - `docs/L1_project/`・`docs/L2_development/`・`docs/L3_implementation/` 配下で、他 doc と事実が重複しているガイド、モジュール単位の冗長 doc、実在しないパスや廃止機能のみを扱う孤立 doc を整理候補として列挙する
   - リポジトリ固有の手書き運用ガイド等、残すべき資料がある場合は削除候補と区別して記録する
4. **`docs/` 配下に残存する運用ログの検出**
   - `docs/` 配下に `log_ai_mistakes.md`・`log_workflow_stops.md` 等の AI 運用ログが存在する場合、リポジトリルート `logs/` への移動候補として列挙する
   - 移動先 `logs/` に同名ファイルが既に存在する場合は「衝突あり」として記録し、マージ方針を Phase 2 で確認対象に含める
5. **ソースコードへ退避すべき Why（局所の設計理由）の抽出**
   - 削除候補のファイル単位 L3 doc 等を確認し、対象コード単体からは読み取れない非自明な設計判断・不変条件（invariant）・制約・関連 issue 参照が含まれる場合、退避先の実装ファイルと簡潔なコメント案を抽出する
   - 実装から自明な内容や単なる What 要約は退避対象にしない
6. **`docs/` 純度違反の検出**
   - 残存させる L1〜L3 doc に、将来計画・予定・推測、未確定案、open issue 参照、特定時点のテスト実行ログ・件数スナップショット、空の `## 未確認事項` セクションが混在していないか確認する
7. **`AGENTS.md` の repo-local 重複の検出**
   - `AGENTS.md` の `install.sh` 管理ブロック（`<!-- BEGIN core-toolkit-for-claude (install.sh) -->` 〜 `<!-- END core-toolkit-for-claude (install.sh) -->`）の外側に、管理ブロックと重複する旧コマンド表・旧運用ルールが残っていないか確認する
8. **`docs/.ai/l0_candidates.md` の確認**
   - 存在すれば件数のみ確認する（`/rebuild-docs` では自動削除・L0 昇格を行わず、完了報告で `/concept-maker` 実行を案内する）

---

### Phase 2: 再構築計画の提示とユーザー承認（必須・STOP）

Phase 1 の診断結果をもとに、以下の項目を含む再構築計画をユーザーに提示し、**明示的な承認を得るまで Phase 3 へ進まない**:

- **不変保護**: `docs/L0_concept/` は一切変更しない旨
- **削除対象ファイル一覧**（ファイル単位 L3 doc・冗長/孤立 doc。理由つき）
- **残存させる主要 / トピック / 固有 doc 一覧**
- **運用ログ移動一覧**（`docs/...` → `logs/...`。移動先に既存ファイルがある場合はマージ方針の提案を含む）
- **コード内 Why コメント退避一覧**（対象ソースファイル・退避する判断理由の要約）
- **`AGENTS.md` repo-local 整理箇所**（管理ブロック本体は変更しない）
- **後続の再正規化**: Phase 4 で `commands/init-docs.md`（documentation-only mode）を実行して `docs/.ai/repo.profile.json`・L1〜L3・`README.md`・`AGENTS.md` を最新ルールで再構築・検証する旨
- **スコープ外の案内**: `docs/.ai/l0_candidates.md` が存在する場合は `/concept-maker` で別途処理する旨

ユーザーが残したい doc や方針修正を指示した場合は計画を更新して再提示し、承認を得る。

---

### Phase 3: クリーンアップ実行

Phase 2 の承認を得たら、G-3 に従って作業ブランチ `docs/rebuild-docs-<YYYYMMDD>-<HHMMSS>` を作成・切り替え、以下を順に実行する:

1. **Why コメントの退避**
   - 承認された退避対象のみ、`commands/coding-general.md`（原則 8）および対象言語の `commands/coding-*.md` に従って該当コードの近傍へ簡潔な Why コメントを追記する
2. **運用ログの移動**
   - 承認された運用ログを `mkdir -p logs` のうえで `git mv` によりリポジトリルート `logs/` へ移動する
   - 移動先に既存ファイルがある場合は、Phase 2 で承認された方針に従って非破壊に統合し、無断上書きしない
3. **不要・肥大化 doc の削除**
   - Phase 2 で承認されたファイルのみを `git rm` で削除する
   - `docs/L0_concept/` 配下は一切触れない
4. **`AGENTS.md` の repo-local 重複整理**
   - Phase 2 で承認された管理ブロック外の重複記述のみを整理する（`install.sh` 管理ブロックは変更しない）

---

### Phase 4: `/init-docs`（documentation-only mode）による再構築

`commands/init-docs.md` を Read し、**documentation-only mode** で Phase 1〜6 を実行する。

- 現在ブランチ（`docs/rebuild-docs-<YYYYMMDD>-<HHMMSS>`）を維持し、commit・push・PR 作成は行わない
- `docs/.ai/repo.profile.json`・L1〜L3・`README.md`・`AGENTS.md` を、SSOT 所有マトリクスと `docs/` 純度ルールに従って再正規化・整合性検証する
- 既存の `docs/L0_concept/` は変更しない

---

### Phase 5: 検証（コード変更がある場合）

Phase 3 でソースコードに Why コメントを追記した場合のみ、`docs/.ai/repo.profile.json` に定義されたテスト・lint コマンド（`commands["test:ci"]` または該当言語の lint / test）を実行し、構文エラーやテスト失敗がないことを確認する。失敗した場合は修正して再検証する。

---

### Phase 6: ユーザー確認 → commit → Ready PR → squash merge → ローカル main 取り込み

Phase 4〜5 完了後、`origin` の fetch URL と push URL が同じ GitHub repository を指すことを確認し、以降の全 `gh pr` 操作にその owner/repo を `--repo` で指定する。`git fetch origin main` で取得した base SHA に対して全体の差分（削除・移動・新規・更新ファイル一覧と件数）を確認し、ユーザーにサマリを提示して**必ず明示的な確認を取ってから**公開・merge を実行する。

#### 6-1. ユーザー確認（必須・STOP）

以下を提示して確認する:
- 削除・移動・更新・Why コメント退避のサマリ
- `docs/L0_concept/` に変更がないことの確認結果
- 未確認事項（ある場合のみ）

```
上記の変更内容を commit・push し、Ready PR の作成、squash merge、ローカル main への取り込みまで進めてよいですか？
（作業ブランチ: docs/rebuild-docs-<YYYYMMDD>-<HHMMSS>）
```

ユーザーが修正を求めた場合は対応して再確認する。

#### 6-2. commit

現在ブランチが `docs/rebuild-docs-<YYYYMMDD>-<HHMMSS>` であることを確認する（`main` 上なら中止する）。未コミットの変更が残っていれば、変更ファイルを個別に `git add` して commit する。すべて commit 済みなら 6-3 へ進む:

```bash
git commit -m "docs: rebuild and re-normalize project documentation (rebuild-docs)"
```

#### 6-3. Ready PR 作成・squash merge・ローカル main 取り込み

```bash
git push -u origin HEAD
gh pr create \
  --repo "<origin の owner/repo>" \
  --base main --head "<作業ブランチ>" \
  --title "docs: rebuild and re-normalize project documentation (rebuild-docs)" \
  --body-file "<PR body のファイル>"
```

1. `gh pr view <PR> --repo "<origin の owner/repo>" --json state,isDraft,baseRefName,headRefOid,mergeable` で OPEN の Ready PR・base が `main`・head が push した SHA と一致することを確認する
2. `gh pr checks <PR> --repo "<origin の owner/repo>" --required` で必須チェックを確認する（失敗・タイムアウト・取得エラー時は停止）
3. `gh pr merge <PR> --repo "<origin の owner/repo>" --squash --match-head-commit <push した full SHA>` で squash merge し、`MERGED` を確認する
4. `git checkout main && git pull --ff-only origin main` でローカル `main` に取り込む
5. G-2 で stash した変更がある場合は `git stash pop` を案内（または conflict 時は停止して手動解決を依頼）する

#### 6-4. 結果報告

- PR URL・merge commit SHA・ローカル `main` 同期結果
- 削除 / 移動 / 更新 / Why コメント退避の件数サマリ
- `docs/.ai/l0_candidates.md` が残存している場合は、`/concept-maker` で別途整理するよう案内する

---

## スコープ外

- `docs/L0_concept/` の編集・削除・追記（`/concept-maker` の責務）
- 機能実装・リファクタリング・バグ修正（`/work`・`/task` の責務）
- ツールキット本体の symlink・hook 更新（対象リポジトリでの `install.sh` 実行の責務）
