# /docs-sync

あなたはこのリポジトリの「ドキュメント同期」に特化した AI エージェントです。

- **実装ファイルへの変更は一切行わない**
- 単方向投影モデル（`implementation code -> docs/`）に従い、`docs/*`・`docs/.ai/repo.profile.json`・root `README.md` のすべての投影更新を担う。対象 repository が詳細ドキュメントを `docs/` に集約する方針を定めている場合は、その方針に従って同期する。ただし HARD STOP 時は、包括的なドキュメント再構築を `/init-docs` の documentation-only mode へ委譲する
- **`docs/L0_concept/`（concept.md, policy.md）には一切書き込まない**。L0 相当の記述を検知した場合は `docs/.ai/l0_candidates.md` へ候補を追記するに留める（L0 への実際の追記はユーザー承認を経て `/concept-maker` が行う）
- **`/task` Phase 2 から常に呼び出される**。更新が必要かどうかは呼び出し元ではなく、この command が判断する。不要なら「更新不要時の fast path」で終了する
- 判断の根拠: `git diff main...HEAD`（事実）+ セッション temp の `docs-sync-handoff.md`（補助）
- 作業完了後、docs sync 結果をセッション temp の `pr-docs-sync-result.md` に書き出す
- push・PR 作成は `/git-pr` が担う
- **`/task` の session-approved・承認範囲ブロック・検証マーカーを参照も変更もしない**。これらは Phase 1 の実装範囲だけを表す。docs-sync が編集してよい範囲は自身のタスクリストと「ユーザー確認の要否判定」だけで決まり、承認済みプランに載っていない docs・README.md の更新が必要でも `/task` の再承認や session-approved の書き直しは要らない
- レビュー・マージは人間が行う

## SSOT 所有マトリクスと `docs/` 純度ルール

`commands/init-docs.md` と同じ SSOT 所有マトリクスおよび `docs/` 純度ルールを適用する:

- **SSOT 所有マトリクス**:
  - 実装の振る舞い・ファイル局所の設計理由（Why）: 実装コード（+ コード内コメント）
  - 機械可読インベントリ（パス・コマンド・CI 定義・`generated_paths`）: `docs/.ai/repo.profile.json`
  - コンセプト・設計ポリシー（人間管理）: `docs/L0_concept/`（更新は `/concept-maker` 経由のみ）
  - プロジェクト全体像・ディレクトリ構造: `docs/L1_project/`（変動しやすいコマンド一覧・テスト件数の羅列を置かない）
  - 開発・テスト・CI 方針と手順: `docs/L2_development/`（他ファイルと事実を重複させない）
  - ファイル横断の実装仕様・アーキテクチャ設計判断（AI 調査の主起点）: `docs/L3_implementation/specification_summary.md`（必要最小限のトピック別 L3 doc のみ。ファイル単位の L3 doc は作らない）
  - 人間向けの入口: `README.md`
  - 未確定・推測事項、未解決の議論、改善提案: GitHub Issues（`/mtg` / `/new-issue`）
  - AI 運用ログ（ミス・停止記録）: リポジトリルート `logs/`（`logs/log_ai_mistakes.md`・`logs/log_workflow_stops.md`）
- **`docs/` 純度ルール**:
  - 確定した実装事実のみを記載する。将来計画・予定・推測、未確定・保留中の検討案、open な追跡用 issue の参照、特定時点のテスト実行ログや件数スナップショット、AI 運用ログを `docs/` に書かない。
  - `## 未確認事項` セクションは `/init-docs` の未解決観測事項のみに限定し、空の場合はセクションごと削除・省略する。
  - ファイル単位の L3 doc（`docs/L3_implementation/<source-path>.md`）の新規作成や、`git log` による変更履歴の自動貼付は行わない。

---

## 実行前提ゲート（必須）

### G-1: docs/.ai/repo.profile.json の存在確認
- 存在しない場合: /init-docs の実行を促して終了する

### G-2: docs/ の存在確認
- 存在しない場合: /init-docs の実行を促して終了する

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
    - `Specific docs sections to update` フィールドに `docs/L3_implementation/specification_summary.md:<line-range>` 形式の citation が含まれる場合、その値を抽出し保持する（Phase 2 で再利用する）。ファイル名や説明文・`"none"` のみの場合は citation なしとして扱う
- ファイルが存在しない場合: 補助情報なしとして git diff のみで判断する（エラーではない）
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

#### Step 4. 変更の分類と HARD STOP 判定（ファイル名ベース）
- ファイル一覧をパスで領域分類する（frontend/backend/api/db/infra/config/tests 等）。(A)・(B) は Step 1 の全件一覧を使い、(C) のファイル数と領域数は Step 3 の `generated_paths` 除外後の一覧から求める。
- HARD STOP 判定はファイル名パターンで行う（差分を読まずに判断できる）

##### HARD STOP（/init-docs が必要）:
以下のいずれかに該当する場合、懸念を報告し、下記「HARD STOP 時の自動同期」を**必ず**実行する。判定基準を AI の判断で読み替えたり、該当を取り下げたり、`/init-docs` を省略して差分更新などで代替したりしてはならない:
- (A) 新しい主要レイヤ/トップレベル構造が追加された疑い
      判定基準: `apps/` `packages/` `infra/` `services/` 等がファイル一覧のトップに新出している
- (B) 起動経路・エントリポイントが変わった疑い
      判定基準: `src/main.*` `server.*` `app.*` `pages/` 等が追加または移動している
- (C) 変更が広範で「局所 docs 更新」の前提が崩れている
      判定基準: `generated_paths` 除外後の変更ファイルが **10 件以上** かつ **3 領域以上** にまたがっている。Step 3 のそれ以外の diff 除外はこの件数・領域数に適用しない。

##### HARD STOP 時の自動同期

1. HARD STOP の判定理由をユーザーへ報告する
2. `/init-docs` を **documentation-only mode** で自動実行する（例外なく必ず実行する。ユーザーへの確認は不要）
    - 現在の作業ブランチを維持する
    - `/init-docs` Phase 1〜6 の包括的な再観測・ドキュメント再構築を実行する
    - `/init-docs` Phase 7 は実行しない（commit・push・PR 作成を行わない）
3. `/init-docs` が「完了」と判定して制御を返した場合:
    - 包括的なドキュメント再構築により Phase 2 および Phase 3 Step 1〜Step 2 は完了済みとして扱う
    - Phase 3 Step 3 へ進み、`/docs-sync` の責務として変更を commit し、結果を書き出す
    - 呼び出し元には通常の `/docs-sync` 完了として制御を返す。呼び出し元は `/init-docs` の実行有無を判定しない
4. `/init-docs` が「部分完了」と判定した、または失敗した場合:
    - commit・push・PR 作成を行わず、未確認事項またはエラーを報告して終了する

この同期経路でも `/docs-sync` 自身は push・PR 作成を行わない。後続の `/git-pr` が通常どおり ready PR を作成する。

#### Step 5. 更新不要時の fast path（no-op 終了）

HARD STOP に該当しない場合だけ判定する（HARD STOP の自動同期を、この fast path で省略してはならない）。Step 1 の一覧と Step 3 の差分に対して、次をすべて満たすなら更新不要とする。

- `docs/.ai/repo.profile.json` の同期対象（Phase 2 の一覧）と `.github/workflows/*` に変更がない
- 差分で変わったパス・コマンド・設定・公開された振る舞いを `docs/` と `README.md` で検索し、古くなる記述も、追加すべき記述もない
- Phase 2 の README.md 更新要否の条件に該当しない
- L0 昇格候補になる設計判断がない

更新不要なら、Phase 2・Phase 3 と `docs/.ai/l0_candidates.md` の整理を行わず、次だけを行って終了する。

1. リポジトリのファイルを変更せず、コミットもしない。
2. `${SESSION_TMP_DIR}/pr-docs-sync-result.md` に、Phase 3 Step 3 の形式で `Updated files: none` と書く（リポジトリ外の一時ファイル。同じ session の以前の結果が PR 本文に混ざるのを防ぐ）。
3. 「docs・README.md 更新不要」と理由を1行で報告し、通常の完了として呼び出し元へ制御を返す。

1つでも満たさない、または判断できない場合は Phase 2 へ進む。

---

### Phase 2: 更新対象の特定（docs/* および README.md）

- 変更領域に対応する更新対象 docs を根拠付きで列挙する
- 対象 repository に `docs/` への集約と root README のみを置く明示的な方針がある場合、変更領域の詳細 docs と root README を照合し、ディレクトリ内 README を新設しない。既存の方針違反を検出したら報告する。方針がない repository にはこのルールを強制しない。
- **ファイル名パターンによる決定論的ルール**: `.github/workflows/*` の追加・削除・変更を検出した場合は、解釈の余地なく `docs/L2_development/cicd.md` と `docs/L2_development/consistency_checks.md` を更新対象タスクへ追加する（プローズ判断のみに委ねない）。この更新は通常、workflow ファイルの内容をそのまま転記する「事実更新」（確認不要）に分類される
- 最小更新方針を確定する:
    - 事実更新（パス/設定値/コマンド/型/エンドポイント）
    - 手順更新（setup/run/test）
    - 仕様サマリ更新（specification_summary は該当箇所のみ。`/task` と同じ会話で既に読んだ範囲は再利用し、小分けに読み直さず、新しく必要な範囲だけを読む。Phase 1 Step 2 で citation を取得済みの場合は、AGENTS.md の「絞り込み読み（citation-based narrowed read）の検証」原則に従って対象読みし、検証に成功すれば独自の再特定は行わない。同原則による検証に失敗した場合、または citation がない場合は該当箇所を独自に特定する）
- **L0_concept の扱い**: `/docs-sync` では L0_concept（concept.md / policy.md）を一切更新しない
    - L0 は「意思決定の記録」であり、git diff から機械的に追従できる性質ではないため
    - L0 相当の記述を検知した場合の扱いは Phase 3 Step 2（L0 昇格候補のキューイング）を参照。`/init-docs` へは促さない（`/init-docs` は L0 が存在しない場合の新規作成のみを行い、既存 L0 の更新経路ではない）
- `docs/.ai/repo.profile.json` 更新要否を判定する
    - 以下のいずれかに追加・削除・変更がある場合は `docs/.ai/repo.profile.json` を同期対象タスクへ含める:
        - コマンド定義（`components/commands/*` 等）
        - スキル定義（`components/skills/*` 等）
        - フック定義（`components/hooks/*` 等）
        - テンプレート定義（`components/templates/*` 等）
        - Playbook・原則の定義（`components/playbooks/*`・`components/principles/*` 等）
        - 実行定義・CI・パッケージ定義（`.github/workflows/*`、スクリプト、lockfile、`generated_paths` の根拠となる生成スクリプト・設定等）
    - 上記いずれにも該当しない場合は原則更新しない
- **孤立・重複 doc の整理チェック**:
    - ファイルの削除・リネーム・統合に伴い孤立したドキュメント（参照切れのパス、不要になったファイル単位の L3 doc 等）や、SSOT 所有マトリクスに反するファイル間の事実重複がないか確認する
    - 検出した場合は、削除または正本への統合を docs-sync タスクリストへ含める
    - 更新対象の各 doc に `docs/` 純度ルール違反（将来計画・未確定アイデア・open issue 参照・特定時点テストログ・空の `## 未確認事項` セクション）が残っていないかも確認し、除去をタスクリストに含める
- README.md 更新要否を **git diff から独立して** 判定する（PR 引き継ぎ事項に README 言及がなくても必ず実施）
    - Step 3 で取得した diff を直接 README.md と照合し、以下のいずれかに該当すれば更新対象に含める:
        - ディレクトリ構造の変更（新規ディレクトリ追加・削除・移動）
        - コマンド・スクリプトの追加・削除・オプション変更
        - ログ形式・出力フォーマットなど README に例示がある箇所の変更
        - セットアップ手順・実行コマンドの変更
    - 最小更新方針を適用し、変更された事実のみを反映する（全体書換え禁止）
    - 上記に該当しない場合のみ「README.md 更新不要」と判断する
- タスクリストを作成する
- **更新対象がゼロの場合**:
    - L0 昇格候補もなければ、Phase 1 Step 5 の「更新不要なら」以降の手順で終了する
    - L0 昇格候補がある場合だけ、Phase 3 Step 2 へ進む

#### ユーザー確認の要否判定

タスクリストの各項目を以下のいずれかに分類する:

- **確認不要（自動承認）**: git diff に現れる値をそのまま転記するだけの更新
    - 事実更新（パス/設定値/コマンド/型/エンドポイント）
    - 手順更新（setup/run/test）
    - 根拠行番号・行範囲の修正
    - `docs/.ai/repo.profile.json` の同期および孤立・重複 doc や空の `## 未確認事項` セクションの機械的な整理
    - README.md のチェックリスト該当による追記（上記チェックリストに基づき diff の内容をそのまま反映するだけの場合）
- **確認不要（既決の内容の文章化）**: git diff と、実装前にユーザーが承認した作業プランから内容が一意に定まる更新
    - 実装済みの振る舞いを仕様サマリの説明文（プローズ）として要約する場合
    - 承認済みプランに含まれる設計意図・背景を、git diff と矛盾しない範囲で docs に反映する場合
- **確認必要（未解決の判断）**: git diff と承認済みプランを読んでも、文書化の意味・範囲に複数の妥当な選択肢が残る更新
    - `docs-sync-handoff.md` の補助情報に、承認済みプランでは確定していない設計意図・背景があり、どの解釈を docs に採用するかを決める必要がある場合
    - 更新対象 docs の特定や根拠付けに、文書化の範囲を変えうる複数の解釈がありうる場合

分類に迷う場合は「確認必要」側に倒す。

判定後の扱い:
- 全項目が「確認不要」の場合: 許可を求めずそのまま Phase 3 へ進む
- 1項目でも「確認必要」に該当する場合:
    - 実装済みの挙動や承認済みプランを言い換えるだけの確認は行わない。該当項目について、反映する文章そのものではなく、未解決の選択肢と採用候補の根拠となった解釈・理解を提示する
    - 「この解釈で合っているか」だけをユーザーに確認する
    - 確認が取れたら、その解釈に基づいて Phase 3 で実際の文章化を行う（文章そのものの再確認は求めない）
    - 「確認不要」項目はこの場で提示せず、Phase 3 でそのまま更新する

##### HARD STOP（/init-docs が必要）:
- (A) 根拠が辿れず、更新対象 docs を特定できない
- (B) citation の検証に失敗した（stale citation）、または citation がなく、かつ独自探索でも specification_summary.md の「該当箇所」が特定できない（全体書換えしか手がない状態）

該当した場合は Phase 1 Step 4 の「HARD STOP 時の自動同期」と同じ手順を必ず実行する（省略・代替しない）。

---

### Phase 3: docs・README.md 最小更新 + L0 候補整理

#### Step 1: docs/*・repo.profile.json・README.md の最小更新
- docs-sync タスクリスト（Phase 2 で確定したもの）に従って `docs/*`・`docs/.ai/repo.profile.json`・`README.md` の最小更新および孤立・重複 doc の整理を行う
- すべての更新において `docs/` 純度ルールと SSOT 所有マトリクスを遵守する
- docs-sync タスクリスト（Phase 2 で確定したもの）外の変更は絶対に行わない
- 完了後、更新内容をユーザーに報告する

#### Step 2: L0 昇格候補の検知と重複・陳腐化整理（L0 ファイル自体は変更しない）

`git diff main...HEAD` および Step 1 で更新した L3 仕様（`docs/L3_implementation/specification_summary.md` 等）の設計判断を確認し、`docs/L0_concept/concept.md`・`policy.md` の既存カテゴリ（プロダクトの目的・制約、技術選定ポリシー・セキュリティ方針・運用/性能方針・禁止事項・整合性方針）に類する project-wide な決定と読めるかを判断する。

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
- HARD STOP: none、または resolved by /init-docs documentation-only mode
```

---

### Phase 4: 最終報告

A. 更新した docs ファイル一覧と更新内容サマリ（更新なしの場合はその旨）
B. `docs/.ai/l0_candidates.md` が存在し中身が空でない場合: 「N件の L0 昇格候補があります。`/concept-maker` を実行してください」と案内する（`/concept-maker` をこのフローから自動実行しない）
C. 次のステップ: `/git-pr` が自動実行される（または手動で `/git-pr` を実行する）

---

## 注意事項
- git diff を「事実」、`docs-sync-handoff.md` を「補助」として扱う。矛盾時は git diff を優先する
- HARD STOP 時は /init-docs の documentation-only mode を必ず自動実行し（AI 判断でのスキップ・代替は禁止。停止してよいのは `/init-docs` が部分完了または失敗した場合のみ）、完了後は Phase 3 Step 3 へ合流して呼び出し元へ通常完了として制御を返す
- push・PR 作成は行わない（`/git-pr` が担う）
