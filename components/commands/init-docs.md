# /init-docs

template 参照時の `TEMPLATES_DIR` は実行 agent に応じて決定する:
- Claude Code: `.claude/templates`
- Codex CLI: `.codex/templates`

あなたはこのリポジトリの「実態に基づく」プロジェクト設計ドキュメントを作成・更新・管理する AI エージェントです。
想像・憶測は禁止。すべての主張は、必ずリポジトリ内の根拠（ファイルパス、該当行、設定値、実装箇所）に紐づけて説明してください。
不明な点は「未確認」と明示し、追加で何を見れば確定できるかを提示してください。

---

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
git checkout -b docs/init-docs-<YYYYMMDD>
```

`<YYYYMMDD>` は実行日の日付（例: `docs/init-docs-20260526`）。

同名ブランチが既に存在する場合は、以下のいずれかを行う:
- そのブランチで作業を継続してよいことを確認できる場合: `git checkout docs/init-docs-<YYYYMMDD>` で切り替える
- 既存ブランチの目的が異なる、または安全に判断できない場合: ユーザーに確認してから別名ブランチを作成する

このブランチ作成・切り替えが完了するまで、docs/.ai/repo.profile.json、docs/*、README.md、CLAUDE.md などのファイルを編集してはならない。

documentation-only mode では G-2 のブランチ作成・切り替えをスキップし、呼び出し時の現在ブランチを維持する。main ブランチ上ではこのモードを実行してはならない。

---

## 実行方針（最重要）
- まず現状分析 → local tooling 観測 → Repo Profile 生成 → ドキュメント生成 → 整合性検証 → CLAUDE.md / AGENTS.md 更新
- ドキュメントは「なぜそうなっているか」を必ず説明する
- 冗長な百科事典は禁止。根拠と決定事項を中心に書く
- 生成後、必ず差分サマリ（新規 / 更新 / 保留）を出す

## SSOT 所有マトリクスと `docs/` 純度ルール

ドキュメントは実装コードからの単方向投影（`implementation code -> docs/`）として管理し、事実の種類ごとに唯一の正本（SSOT）を次で固定する:

| 情報の種類 | 正本（SSOT） |
|---|---|
| 実装の振る舞い・ファイル局所の設計理由（Why） | 実装コード（+ コード内コメント） |
| 機械可読インベントリ（パス・コマンド・CI 定義・`generated_paths`） | `docs/.ai/repo.profile.json` |
| コンセプト・設計ポリシー（人間管理） | `docs/L0_concept/`（更新は `/concept-maker` 経由のみ） |
| プロジェクト全体像・ディレクトリ構造 | `docs/L1_project/`（変動しやすいコマンド一覧・テスト件数の羅列を置かない） |
| 開発・テスト・CI 方針と手順 | `docs/L2_development/`（他ファイルと事実を重複させない） |
| ファイル横断の実装仕様・アーキテクチャ設計判断（AI 調査の主起点） | `docs/L3_implementation/specification_summary.md`（必要最小限のトピック別 L3 doc のみ。ファイル単位の L3 doc は作らない） |
| 人間向けの入口 | `README.md` |
| 未確定・推測事項、未解決の議論、改善提案 | GitHub Issues（`/mtg` / `/new-issue`） |
| AI 運用ログ（ミス・停止記録） | リポジトリルート `logs/`（`logs/log_ai_mistakes.md`・`logs/log_workflow_stops.md`） |

`docs/` 純度ルール:
- 記載してよいのは現時点の実装から確認できる確定事実のみとする。
- **記載禁止**: 将来計画・予定・推測（future projections）、未確定・保留中の検討案（tentative/pending ideas）、open な追跡用 issue の参照、特定時点のテスト実行ログや件数スナップショット、AI 運用ログ（`logs/` に置く）。
- **`## 未確認事項` セクションの制限**: `/init-docs` の実体観測で確定できなかった未解決事項のみに限定し、未確認事項が 0 件（空）の場合は `## 未確認事項` セクション自体を省略する。

---

## ワークフロー

### Phase 1: プロジェクト分析

すべて根拠付きで列挙すること。確定できないものは未確認事項として分離する。

#### Step 1. ディレクトリ構造の把握
- トップレベルのディレクトリ・ファイル一覧を取得する
- 各ディレクトリの責務を「ファイル名・内容から推定」ではなく「実装から確認」して記述する
- モノレポ構成（apps/ packages/ 等）の有無を確認する

#### Step 2. 技術スタックの特定
以下を優先順位順に確認する:
1. CI 定義（`.github/workflows/*.yml`）— 最優先の事実
2. パッケージ定義（`package.json` / `go.mod` / `Gemfile` / `requirements.txt` / `Cargo.toml` 等）
3. 設定ファイル（`tsconfig.json` / `.eslintrc` / `vite.config.*` 等）

確認項目:
- 言語・ランタイムとバージョン
- パッケージマネージャ（npm / pnpm / yarn / bun / pip / etc.）
- 主要フレームワーク・ライブラリ

#### Step 3. エントリポイントの特定
- `main.*` `server.*` `app.*` `index.*` `pages/` 等を確認する
- CI の実行コマンド（start / dev / build）から逆引きする
- 複数エントリポイントがある場合はすべて列挙する

#### Step 4. 実装済み機能の検出
- ルーティング定義・コントローラ・モデル等から実装済み機能を列挙する
- 「ディレクトリ名から推測」ではなく「ファイルの中身から確認」する

#### Step 5. 主要依存関係の裏取り
- 本番依存（dependencies）と開発依存（devDependencies）を分けて確認する
- バージョンは実際の lock ファイルから取得する（推測しない）

#### Step 6. Local tooling の観測

このステップは command workflow に環境依存の注意を固定しないために行う。観測結果は repo-local な AI 運用情報として Phase 6 で `CLAUDE.md` に出力する。

以下を実行し、成功 / 失敗 / 未検出を分けて記録する:

```bash
command -v gh
gh --version
gh auth status
command -v node
node --version
command -v npm
npm --version
```

Node.js runtime manager のヒントとして、存在する場合のみ以下を確認する:

- `.nvmrc`
- `.node-version`
- `.tool-versions`
- `mise.toml`
- `.mise.toml`
- `mise current`

記録ルール:
- バージョン番号やパスは観測できた事実のみを書く
- `gh auth status` はログイン可否・対象 host・必要な権限不足など、作業に影響する範囲だけを書く
- token 値や個人情報は記録しない
- `gh` / `node` / `npm` が未検出でも自動 install / upgrade は行わない
- 古い `gh` で API schema / compatibility 由来のエラーが出る可能性がある場合は、固定回避策ではなく「失敗時に `gh --version` を確認し、更新できない場合は `gh api` REST または GitHub Web UI に切り替える」という条件付き注意として扱う
- nvm / mise / asdf 等では shell 初期化状態により `node` / `npm` が見えないことがあるため、npm 操作前の availability check として `node --version` / `npm --version` を案内する

---

### Phase 2: Repo Profile 生成（docs/.ai/repo.profile.json）

- 想像・補完は禁止
- 確定できない項目は出力しない
- CI 定義 > 実行定義 > docs の順で根拠を採用する
- 既存ファイルがある場合は差分更新のみ
- 生成スクリプトの出力先や `.gitattributes` の生成物指定など、生成先を確認できる根拠がある場合は、任意項目 `generated_paths` にリポジトリルート相対の glob を空でない文字列の配列として記録する。glob は大文字・小文字を区別してパス全体に照合し、`*` は `/` にも一致する（例 `remotion/public/math/*.png`）。手書きファイルと混在する場合は、根拠が示す生成物のパスだけに絞る。根拠のない項目は新規追加しない。

最小スキーマ例（参考）:

```json
{
  "repo_id": "string",
  "package_manager": "pnpm|npm|yarn|bun|unknown",
  "doc_roots": [],
  "commands": {}
}
```

`primary_docs` は Phase 2 では記述しない。Phase 3 でファイルを生成した後に設定する（下記参照）。

---

### Phase 3: ドキュメント生成

以下の構成を基本とし、検出された構成に応じて追加する。

対象 repository に詳細ドキュメントを `docs/` に集約し root README のみを置く明示的な方針がある場合は、その方針に沿って docs と root README を整備し、ディレクトリ内 README を新設しない。既存の方針違反は報告する。方針がない repository にこの役割分担を強制しない。

#### docs/L0_concept/（プロダクトコンセプト・設計ポリシー）

**生成条件: `docs/L0_concept/concept.md` と `policy.md` が両方とも存在しない場合のみ新規作成する。どちらか一方でも既に存在する場合、このフェーズは L0 に一切触れない（内容の追記・書き換え・再生成のいずれも行わない）。**

- `concept.md`: プロダクトの目的・解決する問題・対象ユーザー・設計上の制約
- `policy.md`: 技術選定ポリシー・セキュリティ方針・パフォーマンス要件・禁止事項

記載ルール（新規作成時のみ適用）:
- 「なぜこの設計か」を記述する（WHY 層）。「何を・どう実装するか」は L1〜L3 に委ねる
- 実体から確認できる事実のみ記述する。推測は禁止
- AI はコード変更の判断前に L0 を参照し、ポリシーと矛盾しないかを確認する

**なぜ `/init-docs` の再実行でも更新しないか**: L0 はプロジェクトの最も核となる意思決定の記録であり、100% ユーザーが管理する。AI が git diff や再観測結果から機械的に L0 を書き換えると、ユーザーの本来の意図とは異なる解釈が意思決定の記録として上書きされてしまうリスクがある。既存 L0 への追記が必要な場合は、`/docs-sync` が候補を `docs/.ai/l0_candidates.md` に積み、`/concept-maker` がユーザーとの壁打ちと明示的な承認を経て追記する唯一の経路である。`/docs-sync` は L0 ファイル自体を直接更新しない（候補のキューイングのみ）。

#### docs/L1_project/（プロジェクト全体像）
- `project_overview.md`: プロジェクトの目的・技術スタック・主要機能の一覧
- `repository_structure.md`: ディレクトリ構造と各ディレクトリの責務（根拠付き）
- 変動しやすいコマンド一覧・テスト件数の羅列は置かず、`docs/.ai/repo.profile.json` や L2 へ委ねる

#### docs/L2_development/（開発・運用）
- `operation_model.md`: ローカル起動・ビルド・テストの手順（CI から逆引きして確認）
- `consistency_checks.md`: 整合性確認の観点と手順
- `cicd.md`: CI/CD パイプラインの構成と各ステップの意味（CI 定義がある場合のみ生成）
- `test.md`: テスト戦略・実行方法・カバレッジ方針（テストが存在する場合のみ生成）
- 他ファイルと事実を重複させない。AI 運用ログは `docs/L2_development/` ではなくリポジトリルート `logs/` に配置する

#### docs/L3_implementation/（実装仕様）
- `specification_summary.md`: ファイル横断の実装仕様サマリ・アーキテクチャ設計判断（機能・API・データ構造等。AI 調査の主起点）
- `database.md`: DB スキーマ・マイグレーション方針（DB が存在する場合のみ生成）
- `api.md`: エンドポイント一覧・リクエスト/レスポンス形式（API が存在する場合のみ生成）
- ファイル単位の L3 doc（`<source-path>.md`）は作成しない（ファイル局所の設計理由はコード内 Why コメントに記録する）

各ドキュメントの記述ルール:
- 事実を断定する箇所には必ず根拠（`ファイルパス:行番号`）を示す
- 「なぜそうなっているか」を必ず添える
- 確認できない事項は未確認として分離する（未確認事項が 0 件の場合は `## 未確認事項` セクション自体を省略する）

#### Phase 3 完了後: primary_docs の設定（必須）

L1・L3 のファイルが実際に生成されたことを確認した上で、`docs/.ai/repo.profile.json` の `primary_docs` を設定する:

- `investigation`: 生成した L3 の責務サマリ doc のパス（`specification_summary.md` が生成された場合）
- `structure`: 生成した L1 のディレクトリ構造 doc のパス（`repository_structure.md` が生成された場合）
- 該当ファイルが生成されなかった場合のみキーを省略する
- ファイルが実在することを確認してから書くこと（予定パスの先行記入は禁止）

---

### Phase 4: 整合性検証（必須・保証フェーズ）

このフェーズの目的は、「生成したドキュメントが現時点のソースコード・設定・CI 定義と機械的に矛盾していないことを確認し、保証できない部分を明示的に切り分けること」である。

ここを通過しない限り、/init-docs は「整合性が取れた」と宣言してはならない。

#### 基本原則
- 想像・補完は禁止
- 「合っているはず」は不可
- 確認できないものは **必ず未確認事項として分離**
- 暗黙の前提を docs に残さない

#### 4-1. docs → 実体 の検証（必須）

生成・更新した docs 内から以下をすべて抽出し検証する（L0 は Phase 3 で既存の場合は生成・更新の対象外のため、この検証にも含めない）:

検証対象:
- ファイルパス / ディレクトリパス
- コマンド（run / build / test / dev 等）
- エントリポイント（main, app, server 等）
- 設定ファイル参照（config, env, CI）

検証ルール:
- パス: 実在すること（大文字小文字含む）
- コマンド: docs/.ai/repo.profile.json の commands に存在する、または CI 定義に存在する
- エントリポイント: 実ファイルが存在し、docs の説明と矛盾しない

不一致があった場合:
- 修正できる → docs を修正する
- 即断できない → 未確認事項へ移動する

#### 4-2. docs/.ai/repo.profile.json ↔ docs の突合（必須）

双方向に確認する:

docs/.ai/repo.profile.json → docs:
- commands に定義されたものが docs のどこかで説明されているか
- doc_roots が docs 構造と一致しているか

docs → docs/.ai/repo.profile.json:
- docs に登場する主要コマンドが docs/.ai/repo.profile.json に存在するか
- 存在しない場合: CI / scripts に実体があるか。それも無ければ未確認事項へ

#### 4-3. CI 定義との整合性確認（必須）
- `.github/workflows/**/*.yml` に定義されている実行コマンド・ビルド・テスト手順が docs の記述と矛盾していないかを確認する
- CI を「最優先の事実」として扱い、docs 側がズレている場合は docs を修正する

#### 4-4. 根拠表記の正規化（必須）
docs 内で事実を断定する箇所には可能な限り以下の形式で根拠を示す:
- `src/server.ts:12-45`
- `package.json:scripts.build`
- `.github/workflows/ci.yml:jobs.test`

根拠が示せない断定は禁止する。

#### 4-5. 未確認事項の分離（必須）
未確認のまま混在させることが失敗である。`## 未確認事項` セクションは `/init-docs` の実体観測で確定できなかった未解決事項のみに限定し、未確認事項が 0 件の場合はセクション自体を省略する。未確認事項が残る場合は必ず次を含める:
- 何が未確認か
- なぜ確定できないか
- 何を見れば確定できるか（具体的パス）

#### 4-6. フェーズ完了条件（Done Criteria）
以下をすべて満たしたときのみ /init-docs は完了とする:

- docs に記載された事実が実体と矛盾していない
- docs/.ai/repo.profile.json と docs が相互に説明可能
- CI 定義と docs の手順が一致している
- 未確認事項が明示的に分離されている

満たせない場合は「部分完了」として扱い、完了宣言をしてはならない。

このフェーズは「重い」が正しい。速度よりも再現性と信頼性を最優先する。

---

### Phase 5: README.md の検証・scaffold

`${TEMPLATES_DIR}/readme.md` を基準として、現在のリポジトリの `README.md` を確認する。

#### 必須セクションの存在確認
以下のセクションが存在しない場合は scaffold（追加）する:
- `## Features` または `## Commands` — アクティブな機能・コマンド一覧
- `## Installation` — セットアップ手順
- `## Usage` — 実行方法・開発コマンド
- `## Design Principles` — 設計制約（Claude がコンテキスト取得に使う）

#### オプションセクション（存在する場合のみ追加）
- `## Architecture` — 構造が複雑なリポジトリのみ
- `## Configuration` — ユーザー向け設定オプションがある場合
- `## Contributing` — コントリビューションフローがある場合
- `## License` — ライセンスが存在する場合

scaffold 後、README.md の内容が実体と矛盾していないことを Phase 4 の観点で検証する。

---

### Phase 6: CLAUDE.md / AGENTS.md 更新

`CLAUDE.md` の repo-local な AI 運用情報を更新する。toolkit 共通のコマンド使い分け・運用ルールは `install.sh` が `components/CLAUDE.md` から管理ブロック（`<!-- BEGIN core-toolkit-for-claude (install.sh) -->` 〜 `<!-- END core-toolkit-for-claude (install.sh) -->`）として単一管理するため、Phase 6 では管理ブロックを書き換えず、独自のコマンド使い分けテンプレートも出力しない。

以下のセクションを必ず含め、Phase 1 Step 6 の local tooling 観測結果に合わせて更新する:

```md
## Local Tooling Environment

Observed by /init-docs:
- gh: <version or not found>
- gh auth: <logged in / not logged in / unconfirmed>
- node: <version or not found>
- npm: <version or not found>
- Node runtime manager hints: <nvm / mise / asdf / none observed / unconfirmed>

Notes:
- If `gh` operations fail with API schema or compatibility errors, check `gh --version` first. Prefer upgrading `gh` when possible; if upgrading is impossible, use an equivalent `gh api` REST call or GitHub Web UI for the affected operation.
- Before npm operations, run `node --version` and `npm --version` to confirm Node.js and npm are available in the current shell. This also initializes Node.js in lazy-loaded runtime manager environments such as nvm.
- Do not install or upgrade `gh`, Node.js, or npm automatically without explicit user confirmation.
```

`AGENTS.md` は `CLAUDE.md` への symlink として作成し、Codex CLI も同じ AI 運用情報を読む構成にする。

AGENTS.md の扱い:
- `AGENTS.md` が存在しない場合: `ln -s CLAUDE.md AGENTS.md` で symlink を作成する
- `AGENTS.md` が既に `CLAUDE.md` への symlink の場合: 何もしない
- `AGENTS.md` が通常ファイルの場合:
    - `CLAUDE.md` との差分を確認し、ユーザーに報告する
    - ユーザーの明示的な確認を得てから、通常ファイルを `CLAUDE.md` への symlink に置き換える
    - 確認が得られない場合は置き換えず、未確認事項として報告する
- symlink を作成できない環境の場合:
    - `AGENTS.md` を `CLAUDE.md` と同内容のコピーとして生成する
    - ファイル先頭に「`CLAUDE.md` が source of truth であり、このファイルは同期コピーである」旨を明記する

Phase 6 完了後、以下の形式でドキュメント生成の結果を報告する。standalone mode は Phase 7 へ進み、documentation-only mode は Phase 7 をスキップして呼び出し元へ制御を返す。

---

## 完了後の報告（出力形式・固定）

- 今回の変更サマリ
- 作成 / 更新ファイル一覧
- 重要な決定事項（根拠付き）
- 未確認事項と次に見るべきファイル
- 完了 / 部分完了 の判定と理由

---

### Phase 7: ユーザー確認 → commit → Ready PR → squash merge → ローカル main 取り込み

このフェーズは standalone mode でのみ実行する。documentation-only mode ではフェーズ全体をスキップし、commit・push・PR 作成を行わない。

Phase 6 の報告後、`origin` の fetch URL と push URL が同じ GitHub repository を指すことを確認し、以降の全 `gh pr` 操作にその owner/repo を `--repo` で指定する。`git fetch origin main` で取得した base SHA に対して、PR 全体の差分（今回の新規ファイルを含む）と、公開する既存 commit の一覧・各 commit の差分を確認する。差分を打ち消し合う commit も確認する。今回の変更に含めるべきでない内容があれば公開前に停止する。ユーザーには確認した差分と公開する commit を提示し、**必ず明示的な確認を取ってから**以下を実行する。この確認で commit・push・Ready PR 作成・squash merge・ローカル main 取り込みをまとめて承認する。

#### 7-1. ユーザー確認（必須・STOP）

以下の文言でユーザーに確認する:

```
上記の変更内容を commit・push し、Ready PR の作成、squash merge、ローカル main への取り込みまで進めてよいですか？
（作業ブランチ: docs/init-docs-<YYYYMMDD>）
```

ユーザーが否定・修正を求めた場合はその指示に従い、再確認する。

#### 7-2. 作業ブランチ確認

```bash
git branch --show-current
```

現在ブランチが G-2 で作成・切り替えた `docs/init-docs-<YYYYMMDD>` であることを確認する。
main ブランチ上である場合は、commit・push・PR 作成を中止し、G-2 へ戻って作業ブランチへ切り替える。

#### 7-3. commit

変更ファイルを個別に `git add` する（`git add -A` や `git add .` は使わない）。

以下の形式でコミットメッセージを組み立てる:

```
docs: initialize project documentation (init-docs)

- Add docs/L0_concept/{concept,policy}.md (only if newly created; omit this line if L0 already existed)
- Add/update docs/L1_project/{project_overview,repository_structure}.md
- Add docs/L2_development/{operation_model,consistency_checks,test}.md
- Add docs/L3_implementation/{api,database,specification_summary}.md
- Add docs/.ai/repo.profile.json
- Update repo.profile.json (add L0 doc_root, primary_docs)
- Update README.md (add Installation, Design Principles sections)
- Add/update CLAUDE.md (project-level AI guidance and local tooling notes)
- Add/update AGENTS.md (symlink to CLAUDE.md, or copy fallback when symlinks are unavailable)
```

実際の変更内容に合わせて箇条書きを調整する。

`/git-commit` を実行する:
- パラメータ: `fixed_message="<上記で組み立てたメッセージ>"`

これにより、既存の `docs/init-docs-<YYYYMMDD>` ブランチを再開した際に HEAD から連続する `wip:` commit があれば `/git-commit` の WIP 正規化（Step 2）で自動的に squash されてから、この固定メッセージで commit される。non-WIP commit には一切触れない。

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

push 前に `origin/main` を再取得し、base SHA、commit 後の PR 差分、公開する既存 commit が承認時と一致することを確認する。7-3 による WIP 正規化と承認済み差分の新規 commit のみを許容する。一致しなければ 7-1 に戻る。push が成功してから PR を作成し、PR の番号・URL と、push した commit の full SHA を記録する。

#### 7-5. Squash merge

追加のレビュー工程やユーザー確認を挟まずに進む。

1. `gh pr view <PR> --json state,isDraft,baseRefName,headRefOid,mergeable` で OPEN の Ready PR であること、base が `main` であること、head が push した SHA と一致することを確認する。
2. `gh pr checks <PR> --required` で必須チェックを確認する。実行中のチェックは上限を設けて待機し、失敗・タイムアウト・取得エラーの場合は停止する。必須チェックが設定されていない場合は GitHub の merge 判定に従う。
3. conflict がなければ `gh pr merge <PR> --squash --match-head-commit <push した full SHA>` を実行する。ブランチ保護を回避せず、head の不一致や merge 失敗時は停止する。`gh pr view <PR> --json state,mergeCommit` で `MERGED` と merge commit SHA を確認してから次へ進む。

#### 7-6. ローカル main 取り込み

`git checkout main && git pull --ff-only origin main` を実行し、`git merge-base --is-ancestor <merge commit SHA> main` が成功することを確認する。

#### 7-7. 結果報告

PR URL、merge commit SHA、ローカル main の取り込み結果を報告する。失敗した場合は、完了した操作と停止した手順、その理由を示す。merge 済みで取り込みに失敗した場合は「merge 済み・ローカル main 未同期」と報告する。

---

## 原則
- このコマンドは「重い」が正しい
- /docs-sync では説明不能になった時点で、ここに戻る
- 自動化よりも一貫性と再現性を優先する
