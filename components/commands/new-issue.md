# /new-issue

漠然としたアイデアを 1 件または複数件の整形された GitHub issue に変換する、`/work` の前段に置く任意のエントリポイントです。実装は行いません（実装はユーザーが作成された issue 番号に対して別途 `/work` を呼びます）。

- `/work` と独立した任意の pre-step です。`/work` 単独利用は従来通りサポートされます
- 起点情報は全てユーザーから引き出します。AI による補完・推測は禁止
- 作成する issue は `${TEMPLATES_DIR}/issue.md` の構成に従います
- **issue のタイトル・本文は英語で記述する**
- スコープが 1 件の coherent unit を超えると判断した場合、明示的な分割理由付きで複数 issue に分けて作成します
- 複数 issue に親子関係を持たせる際は、GitHub の native sub-issue で進捗を追跡する親（tracking）issue を作成します（Step 3 参照）

template 参照時の `TEMPLATES_DIR` は実行 agent に応じて決定する:
- Claude Code: `.claude/templates`
- Codex CLI: `.codex/templates`

---

## ワークフロー

### Step 0: 前提確認

- 現在ブランチが `main` であることを確認する（実装は伴わないため、ブランチ切り替え・ゲートは不要）
- `gh auth status` でログイン済みであることを確認する

### Step 1: アイデア捕捉

ユーザーに以下を尋ねる:

- 解決したい問題・実現したいことは何か（1〜2 文で）
- どのような場面・利用シーンを想定しているか

不明瞭な点があれば短く追加質問する。**推測で埋めない**。

### Step 2: 明確化

Step 1 で得た情報をもとに、以下のうち未確定の項目を 1 件ずつユーザーに確認する:

- 背景（なぜ今これが必要か。既存の不便・直近の出来事・上流の意思決定など）
- 現状の挙動（既存機能・既存コマンド・既存ファイルへの言及があれば、現状を簡潔に把握）
- 制約（変えてはいけないもの、互換性、運用上の前提）
- 完了条件のシグナル（何が起きれば「完了」と判定できるか）

回答を整理する。**この時点では個別の内容確認は求めない** — 整理結果は Step 4 で作成する完成ドラフトに反映し、認識ズレの確認は Step 4 の単一承認にまとめる。

### Step 3: スコープ判定（ユーザー選択必須）

スコープを分割するかどうかは **ユーザーが決定する**。以下の 4 つの選択肢を提示し、選択を仰ぐ:

1. **issue を分割しない** — 1 件のシンプルな issue として作成する
2. **1 つの issue で Phase 分割** — 1 件に保ち、本文 Scope に Phase 1 / Phase 2 / ... を明示する
3. **親子issue として分割（N 件）** — 1 件の親（tracking）issue と、それに紐づく N 件の子issue を GitHub の native sub-issue として作成する。親issue本文に子issue一覧や Markdown task list は記載しない（分割案を提示する）
4. **単体で分割（N 件）** — 親子関係を持たない、独立した関心ごとの issue を N 件作成する（分割案を提示する）

**Claude の推奨: [1 / 2 / 3 / 4] — [Step 1/2 の事実に基づく理由]**

**ルール:**
- 推奨の根拠は Step 1/2 で得た**事実のみ**を引用する（推測・補完禁止）
- ユーザーが選択するまで Step 4 へ進まない
- ユーザーが追加情報を求めた場合は応じる。Step 2 で漏れていた論点が出た場合は Step 2 に戻って明確化する

**選択結果と Step 4 の対応:**
- [1] を選択 → 1 件のドラフト（Phase 構造なし）
- [2] を選択 → 1 件のドラフト（本文 Scope に Phase 構造を含める）
- [3] を選択 → 親 1 件 + 子 N 件 = 計 N+1 件のドラフト（Step 4「親子issue化」の構成に従う）
- [4] を選択 → N 件のドラフト（各 issue を独立して作成）

### Step 4: ドラフト作成・ラベル選定・承認

作成対象の各 issue について、`${TEMPLATES_DIR}/issue.md` の構成に従ってドラフトを作成する:

- タイトル: 英語、簡潔に what + 主目的を表現する
- 本文の各セクション（Overview / Background / Scope (initial estimate) / Done Criteria）を埋める
- 埋められない箇所は推測せず、ユーザーに確認する
- 「Changes Already Made in /patch」「Additional Scope」セクションは `/new-issue` では使用しない（テンプレートのコメント通り削除する）

#### 親子issue化（Step 3 で [3] を選択した場合）

- 子issue（N 件）は通常のドラフトのまま作成する（内容の変更なし）
- 親issue 1 件は `${TEMPLATES_DIR}/issue.md` の構成に従い、親としての目的・全体の完了条件・子issueに共通する制約を記載する。子issue一覧、Markdown task list、子issue番号のプレースホルダは記載しない
- 親issueの `Done Criteria` は必須とする。子issueが全て closed になっただけでは満たされない、親全体の目的に対する検証可能な項目（成果物・振る舞い・テスト結果など、確認方法が分かるもの）を箇条書きで記載する。`/close-issue` は親を close する前にこの項目を1つずつ確認するため、「子issueが全て完了する」だけの記述は完了条件として認めない。検証可能な項目を書けない場合は、ドラフトを提示せずユーザーに確認する

#### 依存関係（blocked by）の宣言（複数 issue のバッチのみ）

親子issue化・単体分割いずれの複数 issue バッチでも、各ドラフトは `blocked by`（先に完了すべき issue と、その技術的理由）を宣言できる。

- 含めるのは技術的依存のみ（先行 issue が merge されないと着手・検証できない等）。単なる順序の好みは含めない
- 宣言は「どの issue（ドラフト）が、どの issue（ドラフト）に blocked されるか」と理由を、ドラフト提示時に明示する。依存がなければ `blocked by: none`
- 循環する依存は宣言しない
- 依存関係はドラフト・ラベルと同じ単一承認に含めて提示する（別の承認は設けない）

#### ラベル選定（提示より先に行う）

各 issue に付与するラベルを、ドラフトを提示する前に決定する:

1. `gh label list` で既存ラベルを取得する。`/task` からの委譲時は `--repo <承認済み repository>` を明示する
2. issue の内容（タイトル・Overview・Scope）に基づいて最も適切なラベルを選定する

**適切なラベルが存在しない場合:** 推奨する新規ラベルを以下の形式で用意する（この時点ではまだ `gh label create` を実行しない）:
  - name: `<ラベル名>`
  - description: `<説明>`
  - color: `<16進カラーコード（例: #0075ca）>`

#### 提示・単一承認

**`/task` から Step 4〜Step 5 のみを実行する場合（issue 番号未確定時の自動生成経路）は、この「提示・単一承認」を丸ごとスキップし、直接 Step 5 へ進む。** `commands/task.md` 側のプラン承認と session-approved の管理を再利用する。受け取った repository の scope を `/work` G-2 に従って書き込み直前に確認する。新規ラベルはプランで承認済みの場合に限り `gh label create --repo <承認済み repository>` で作成する。適切な既存ラベルがなく新規作成が承認されていない場合は、ラベルを付けずに issue を作成する。

standalone 起動（`/new-issue` を直接呼んだ場合）はここで以下を**まとめて一度に**提示する:

- 全件のドラフト（タイトル・本文）
- 複数 issue のバッチでは、各 issue の `blocked by` 依存関係と理由
- 各 issue に選定した既存ラベル、または提案する新規ラベル（name/description/color）

「この内容で issue を作成します。ドラフト内容・ラベル・作成実行をまとめて承認しますか？」と確認する。

- 修正を求められた場合: 該当箇所を修正し、この提示・承認をやり直す（解消するまで繰り返す）
- 拒否された場合: 作成を中止し、Step 1 に戻るか終了するかをユーザーに確認する
- 承認された場合: この 1 回の承認を以下の一括認可として扱い、以降は個別に再確認しない:
    - 各 issue のタイトル・本文
    - 宣言した `blocked by` 依存関係
    - 選定した既存ラベル、または新規ラベルの作成
    - `gh issue create` の実行

承認を得た場合、以下の Bash コマンドで session-approved ファイルの正確なパスを解決する（`hooks/lib/session-paths.sh` が `hooks/lib/session-id.sh` の `session_id_resolve` を再利用して1行で絶対パスを返す）:
- Claude Code: `bash .claude/hooks/lib/session-paths.sh session-approved`
- Codex CLI: `bash .codex/hooks/lib/session-paths.sh session-approved`
- 注: session-approved / session tmp は repository 別（`sessions/<sid>/<repo-key>/`）。repository root から実行する。repository を解決できない場合は exit 1 となるため、session-approved / session tmp を使う処理はスキップする（issue #515）

出力された1行の絶対パスに、Write ツールで以下を書き込む（1行1エントリ）:
- `tool:gh_issue_write:0`（N は `gh issue create` を承認させるためのプレースホルダ。`create` は対象番号を持たず N の値を検査しないため、issue 番号が未確定なこの時点でも機能する）
- 新規ラベルの作成が承認された場合のみ: `tool:gh_label_write`

注: session-approved はこの Step で 1 度だけ書き込む。実行中にスコープを追加しようとすると hook がブロックする（書き換えて再検証する手順はない）。

新規ラベルの作成が承認された場合、ここで作成する（承認は上記の一括承認に含まれるため再確認しない）:
```bash
gh label create --name "<name>" --description "<description>" --color "<color>"
```

### Step 5: issue 作成

各 issue を作成する。ラベルが決定している場合は `--label` を付与する:

`/task` からの委譲時は下記の `gh issue create` に `--repo <承認済み repository>` を必ず付ける。変更・未確認事項があれば、書き込み前に呼び出し元へ返す。

```bash
# ラベルあり
gh issue create --title "<English title>" --label "<label>" --body-file - <<'EOF'
<English body>
EOF

# ラベルなし
gh issue create --title "<English title>" --body-file - <<'EOF'
<English body>
EOF
```

各作成で得られた issue 番号と URL を保持する。

**親子issue化した場合（Step 3 で [3] を選択した場合）の作成順序（必須）:**
1. 親issueを作成する
2. 子issue（N 件）を全件作成する
3. 各子issueを親issueの native sub-issue として紐付ける。親子関係はこの native sub-issue のみを source of truth とし、親issue本文の Markdown task list や子issueへの親参照コメントは作成しない

**`blocked by` 依存関係の設定（承認済みの依存がある場合のみ）:**

全 issue の作成と、親子issue化した場合の native sub-issue 紐付けが完了した後に、承認済みの依存関係を GitHub の native dependency（`blocked_by`）として設定する。親子issue化したバッチ・単体分割のバッチの両方が対象。ブロックされる側の issue に対して、ブロックする側の issue を指定する:

```bash
gh issue edit <blocked issue number> --add-blocked-by <blocker issue number>
```

- 依存関係の source of truth は native `blocked_by` のみ。issue 本文の散文やコメントへ重複記録しない
- 依存の設定は既存の `gh issue edit` / `gh api` 書き込みと同じ経路・既存の承認挙動で行う。新しい承認や許可リストの追加は必要としない
- 設定に失敗しても、作成済みの issue は rollback しない（close・削除しない）。残りの関係の設定は続行し、失敗した関係（blocked issue・blocker・エラー内容）を Step 6 で報告する
- native dependency を設定できない環境では、本文・コメントへフォールバックしない。失敗した関係として報告する

### Step 6: 引き継ぎ案内

作成した issue を一覧で報告する:

- 件数（1 件 or 複数件）
- 各 issue の番号・タイトル・URL
- 親子issue化した場合は、親issueの番号・URLと、子issueが native sub-issue として紐付いている旨を明記する
- 設定した `blocked_by` 依存関係（blocked issue → blocker）を一覧し、設定に失敗した関係があれば失敗として明記する（rollback していない旨を含む）
- 次のステップとして「実装に進む場合は `/work` を呼んでください。issue 番号を渡すと該当 issue を起点に作業を開始できます」と案内する
- **`/work` を自動呼び出ししない**。ユーザー任意で次の操作を選択させる

---

## スコープ外

- 実装・コード変更・ブランチ作成
- PR 作成・ドキュメント同期
- 既存 issue の編集・クローズ（今回のバッチで作成した issue 間の `blocked_by` 設定を除く）

これらは `/work` および委譲先のコマンドが担う。`/new-issue` は issue 作成のみで完結する。
