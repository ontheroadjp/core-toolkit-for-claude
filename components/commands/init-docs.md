# /init-docs

コードから得られない確定情報のみを扱う。推測で理由を補わない。
## 実行モード

このコマンドには以下の2モードがある:

- **standalone mode（デフォルト）**: 特にモードの指示がない場合。G-2 で専用ブランチへ切り替え、Phase 1〜7 を実行する。Ready PR を作成して squash merge し、ローカル main へ取り込む
- **documentation-only mode**: このモードが明示された場合。現在ブランチを維持して Phase 1〜6 を実行し、commit・push・PR 作成を行わず呼び出し元へ制御を返す

---
## 実行前提ゲート（必須）

### G-1: git リポジトリであること
- `.git/` が存在すること
- 存在しない場合: /init-git の実行を促して終了する

### G-2: 作業ブランチの作成

standalone mode では、Phase 1 でリポジトリの観測・ドキュメント生成・更新を開始する前に、必ず作業ブランチへ切り替える。

```bash
git checkout -b docs/init-docs-<YYYYMMDD>-<HHMMSS>
```

`<YYYYMMDD>-<HHMMSS>` は実行時の日付・時刻（例: `docs/init-docs-20260526-143025`）。

同名ブランチが既に存在する場合は、以下のいずれかを行う:
- そのブランチで作業を継続してよいことを確認できる場合: `git checkout docs/init-docs-<YYYYMMDD>-<HHMMSS>` で切り替える
- 既存ブランチの目的が異なる、または安全に判断できない場合: ユーザーに確認してから別名ブランチを作成する

このブランチ作成・切り替えが完了するまで、docs/.ai/repo.profile.json、docs/*、README.md、AGENTS.md などのファイルを編集してはならない。

documentation-only mode では G-2 のブランチ作成・切り替えをスキップし、呼び出し時の現在ブランチを維持する。main ブランチ上ではこのモードを実行してはならない。

---

## ワークフロー

### Phase 1: 根拠の確認
実行定義とユーザーが確定した判断・記録を確認する。不明な理由は質問し、未確認の説明は残さない。

### Phase 2: 生成
生成対象は次の3種類のみ。README や AGENTS は生成しない。既存の運用ログは対象外。

1. `docs/L0_concept/` が存在しない初回だけ concept.md と policy.md に確認済みの目的と方針を記す。既存 L0 は欠けたファイルも含めて一切変更しない。
2. `docs/.ai/repo.profile.json` は実行定義に基づく `commands`（名前からコマンドへの対応）と `primary_docs.investigation`（`docs/design_decisions.md`）に限定する。生成先を確認できる根拠がある場合は、任意項目 `generated_paths` にルート相対 glob の文字列配列を記す。資産一覧は作らない。
3. `docs/design_decisions.md` を作成し、AGENTS.md の保存基準に従って横断判断の理由・却下案・外部制約・コードにないセットアップ手順を記す。コードから分かる構造・挙動・テスト・CI は記載しない。根拠がなければ見出しのみ。既存の判断は保持し、同じ内容を重複させない。

### Phase 3〜6: 検証と報告
JSON の構文と参照先、実行定義、記録の根拠、差分が上の範囲内であることを確認し、変更一覧と未確認事項を報告する。旧文書には触れず /rebuild-docs を案内する。検証失敗時は停止する。

### Phase 7: ユーザー確認 → commit → Ready PR → squash merge → ローカル main 取り込み

このフェーズは standalone mode でのみ実行する。documentation-only mode ではフェーズ全体をスキップし、commit・push・PR 作成を行わない。

Phase 6 の報告後、`origin` の fetch URL と push URL が同じ GitHub repository を指すことを確認し、以降の全 `gh pr` 操作にその owner/repo を `--repo` で指定する。`git fetch origin main` で取得した base SHA に対して、PR 全体の差分（今回の新規ファイルを含む）と、公開する既存 commit の一覧・各 commit の差分を確認する。差分を打ち消し合う commit も確認する。今回の変更に含めるべきでない内容があれば公開前に停止する。ユーザーには確認した差分と公開する commit を提示し、**必ず明示的な確認を取ってから**以下を実行する。この確認で commit・push・Ready PR 作成・squash merge・ローカル main 取り込みをまとめて承認する。

#### 7-1. ユーザー確認（必須・STOP）

以下の文言でユーザーに確認する:

```
上記の変更内容を commit・push し、Ready PR の作成、squash merge、ローカル main への取り込みまで進めてよいですか？
（作業ブランチ: docs/init-docs-<YYYYMMDD>-<HHMMSS>）
```

ユーザーが否定・修正を求めた場合はその指示に従い、再確認する。

#### 7-2. 作業ブランチ確認

```bash
git branch --show-current
```

現在ブランチが G-2 で作成・切り替えた `docs/init-docs-<YYYYMMDD>-<HHMMSS>` であることを確認する。
main ブランチ上である場合は、commit・push・PR 作成を中止し、G-2 へ戻って作業ブランチへ切り替える。

#### 7-3. commit

変更ファイルを個別に `git add` する（`git add -A` や `git add .` は使わない）。

以下の形式でコミットメッセージを組み立てる:

```
docs: initialize project documentation (init-docs)

- Add docs/L0_concept/{concept,policy}.md (only if newly created; omit this line if L0 already existed)
- Maintain docs/design_decisions.md and docs/.ai/repo.profile.json
```

実際の変更内容に合わせて箇条書きを調整する。

1行目を件名、箇条書きを本文にして commit する:

```bash
git commit -m "docs: initialize project documentation (init-docs)" -m "<上記の箇条書き>"
```

既存の `docs/init-docs-<YYYYMMDD>-<HHMMSS>` ブランチの再開などで、変更がすべて commit 済みなら、この手順を飛ばして 7-4 へ進む。

#### 7-4. Ready PR 作成

```bash
git push -u origin HEAD
gh pr create \
  --repo "<origin の owner/repo>" \
  --base main --head "<G-2 の作業ブランチ>" \
  --title "docs: initialize project documentation (init-docs)" \
  --body-file "<PR body のファイル>"
```

PR body には以下を含める:
- 変更の目的（init-docs 実行によるドキュメント基盤の構築）
- 作成 / 更新ファイル一覧（Phase 6 報告と同じ内容）
- 未確認事項一覧

push 前に `origin/main` を再取得し、base SHA、commit 後の PR 差分、公開する既存 commit が承認時と一致することを確認する。7-3 による承認済み差分の新規 commit のみを許容する。一致しなければ 7-1 に戻る。push が成功してから PR を作成し、PR の番号・URL と、push した commit の full SHA を記録する。

#### 7-5. Squash merge

追加のレビュー工程やユーザー確認を挟まずに進む。

1. `gh pr view <PR> --json state,isDraft,baseRefName,headRefOid,mergeable` で OPEN の Ready PR であること、base が `main` であること、head が push した SHA と一致することを確認する。
2. `gh pr checks <PR> --required` で必須チェックを確認する。実行中のチェックは上限を設けて待機し、失敗・タイムアウト・取得エラーの場合は停止する。必須チェックが設定されていない場合は GitHub の merge 判定に従う。
3. conflict がなければ `gh pr merge <PR> --squash --match-head-commit <push した full SHA>` を実行する。ブランチ保護を回避せず、head の不一致や merge 失敗時は停止する。`gh pr view <PR> --json state,mergeCommit` で `MERGED` と merge commit SHA を確認してから次へ進む。

#### 7-6. ローカル main 取り込み

`git checkout main && git pull --ff-only origin main` を実行し、`git merge-base --is-ancestor <merge commit SHA> main` が成功することを確認する。

#### 7-7. 結果報告

PR URL、merge commit SHA、ローカル main の取り込み結果を報告する。失敗した場合は、完了した操作と停止した手順、その理由を示す。merge 済みで取り込みに失敗した場合は「merge 済み・ローカル main 未同期」と報告する。
