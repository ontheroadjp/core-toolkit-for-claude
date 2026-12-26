# /patch

このファイルは `commands/work.md` から Read されることを前提とした、docs 変更を伴わない軽微な修正専用のワークフローです。ゲート確認・ルーティング判定・stash 管理は work.md が担います。

- issue 不要 / docs-sync 不要
- branch + commit → PR → CI → squash merge → ローカル `main` 同期。プラン承認後にユーザー確認は挟まない
- ドキュメント変更が必要になった場合は task フローへエスカレーションする

template 参照時の `TEMPLATES_DIR` は実行 agent に応じて決定する:
- Claude Code: `.claude/templates`
- Codex CLI: `.codex/templates`

---

## ワークフロー

### Phase 1: 実装

#### Step 1: 現状調査の引き継ぎと補完

- work.md の現状調査結果を引き継ぐ
- `docs/.ai/repo.profile.json` および `docs/L3_implementation/specification_summary.md` は work フェーズで既に Read 済みのため、再度 Read しない
- Step 2（プラン確認）に必要な情報が不足している場合のみ、差分を調査・補完する

#### Step 2: プラン確認（必須・スキップ不可）

次の内部プランを作り、実装・範囲確認・レビューに使う。計画中は全検証を実行しない:

- 変更内容サマリと完了条件
- 検証方法: 実装中に実行する関連テストと、最後の commit の後に1回実行する全検証（選び方は `commands/task.md` Step 2 の「検証方法」と同じ）
- 利用ツール: `tool:git_write`（git add / commit / stash / checkout 等）
- 新規作成ファイル（絶対パス）
- 編集ファイル（絶対パス）

ユーザーには内部プランを見せず、`commands/task.md` Step 2 の「ユーザーへの提示」の形式（変更前と変更後、承認の質問1つ、該当する場合だけの追加行）で明確な許可を得る。内部プランは求められたら全文を表示する。承認の質問には「承認後は merge まで、追加の確認なしで進めます」と明記する。要約への承認は内部プラン全体への承認とする。

配送先は承認後に固定したスナップショットと push 直前に照合する（`/work` G-2）。`logs/log_ai_mistakes.md` と `logs/log_workflow_stops.md` への追記は `commands/work.md` の「ミス・停止ログへの自動追記（共有契約）」による常設規則であり、プラン項目にしない。

ユーザーから OK が出た場合:
    - 承認範囲ブロックのパスを解決する（`hooks/lib/session-paths.sh` が repository 別の絶対パスを 1 行で返す。issue #316/#515）:
        - Claude Code: `bash .claude/hooks/lib/session-paths.sh approved-scope`
        - Codex CLI: `bash .codex/hooks/lib/session-paths.sh approved-scope`
      解決に失敗した場合（hook 未実行・repo 外）は session-approved 処理をスキップして Step 3 へ進む。
    - 承認範囲ブロックを書く: Write ツールで上記パス（`approved-scope.txt`）に、プランでユーザーが承認した entry だけを 1 行 1 エントリで書く。許可される entry は `tool:git_write` と、新規作成・編集ファイルの絶対パス（`file:/abs/path/to/file.md`）のみ。相対パス・glob・リポジトリ外のパスは書かない。**`session-approved` への手動二重書き込みは行わない**（検証スクリプトが未作成の `session-approved` を検証済み `approved-scope.txt` から原子的に生成する）。
    - 検証する: `bash .claude/scripts/verify-session-approved.sh`（Codex CLI は `.codex/scripts/...`。issue 番号は不要）を実行する。`OK` なら `session-approved` 生成・検証マーカー書込みが完了し、hook が参照する。`NG: ...` は理由に従って修正し再実行する（最大 3 回）。`STOP: ...` と exit 2 は作業を止めて報告する（詳細は `commands/task.md` Phase 1 Step 2）
    - 注: 検証後の `session-approved` は write-once で、Write では書き換えない。実行中にスコープを追加しようとすると hook がブロックする。スコープ変更が必要になった場合は作業を止めてユーザーに報告し、再承認を得たうえで新しい承認範囲ブロックを書き、`verify-session-approved.sh amend` を実行する（`amend` は hook の自動承認対象ではなく、通常の権限確認に従う）。
    - Step 3 へ進む

ユーザーから質問や変更があった場合:
    - ユーザーの質問・変更に対応する

#### Step 3: 実行

- ブランチ作成:
    ```bash
    git checkout -b patch/<変更内容を表す slug>
    ```
- 作業ブランチへ切り替えた直後、現在のブランチ名を Git から取得し、Claude Code では以下を実行して会話スレッド名を `/rename <作業ブランチ名>` と同じ結果になるよう更新する。Codex CLI ではこの操作をスキップする。ブランチ名を推測・手入力してはならない。スレッド名の更新に失敗しても、Git のブランチ切替や以降の実装を中断してはならない。

    ```bash
    branch_name="$(git branch --show-current)"
    bash .claude/scripts/rename-thread.sh "$branch_name" || true
    ```
- ソースコードを修正する場合は、修正前に対象ファイルの言語に応じたコマンドを Read し、記載された原則を適用すること:
    - Python (.py): `commands/coding-py.md`
    - JavaScript (.js): `commands/coding-js.md`
    - TypeScript (.ts): `commands/coding-ts.md`
    - React (.jsx): `commands/coding-js.md` → `commands/coding-react.md`
    - React + TypeScript (.tsx): `commands/coding-ts.md` → `commands/coding-react.md`
    - Next.js（`next` dependencyまたはNext.js configで判定）: 上記に加えて `commands/coding-nextjs.md`
    - Shell script (.sh): `commands/coding-sh.md`
    - その他の言語: `commands/coding-general.md`
- 変更を実施し、関連テストだけを実行する（ユーザー確認不要）。全検証は Phase 2 で1回だけ行う
- 実行中にミスが発生した場合、または停止した場合は、`commands/work.md` の「ミス・停止ログへの自動追記（共有契約）」に従って、`patch/<slug>` 上で該当ログへ追記し、通常の commit に含める
- コミットは複数回でも可。各コミットで `/git-commit` を実行する
    - パラメータ: `issue_number=none`, `allowed_types=[fix, refactor, chore, style, test, docs]`
    - 注: patch フローは新機能追加を行わないため `feat` は許可しない

---

### Phase 2: 経路の判定と PR 作成

ユーザー確認を挟まずに進む。

1. 最後のコミットの後、`bash .claude/scripts/verify-session-approved.sh release`（Codex CLI は `.codex/scripts/...`）で Phase 1 のガードを終了する。失敗した場合は停止して報告する。
2. main 以外のブランチにいること、`git log origin/main..HEAD --oneline` が今回の commit だけであること、`worktree-status.sh` の出力が空であることを確認する。満たさなければ停止して報告する。
3. merge 経路を判定する。toolkit 自身を変更した場合に作業ブランチの規則を使わないよう、手順も `origin/main` 版を読む。
    - `git fetch origin main` を実行する。`readlink -f .claude/scripts/check-delivery-snapshot.sh`（Codex CLI は `.codex/scripts/...`）の出力から末尾の `/components/scripts/check-delivery-snapshot.sh` を除き、`<toolkit_root>` とする
    - `git -C "<toolkit_root>" show origin/main:components/commands/patch-merge.md` を読み、「main 版スクリプトの取り出し」と「経路の判定」を `HEAD` に実行する。取得できなければ結果を `review-merge` とみなす
    - 結果が `patch-merge` / `review-merge`: 理由とともに記録して次へ進む
    - 結果が `task`: push せず、下記「エスカレーション（patch → task）」へ進む
4. 全検証を、最後の commit の head で1回実行し、full head SHA と結果を記録する。
    - 失敗したら push しない。承認済みプランの範囲内で直せる場合だけ、修正・関連テスト・`/git-commit` を行い、2 からやり直す。範囲外の修正や実行できないコマンドがある場合は停止して報告する
    - 検証コマンドが repository に存在しない場合は「検証手段なし」と記録して進む
5. `SESSION_TMP_DIR` に次を書き出す（英語）。
    - `pr-title.txt`: `<type>: <description>`（主な commit と同じ type）
    - `pr-body.md`: `${TEMPLATES_DIR}/pr.md` をもとにした本文。`Closes` 行は削除する。判定結果（`path`・`reason`）を `Notes for Reviewers` に書く
6. `/git-pr` を `caller: patch` で実行する。push 直前の `check-delivery-snapshot.sh` が `OK` 以外なら、push せず停止して報告する。

### Phase 3: merge

PR の URL と push した full SHA を使い、判定された経路で merge する。CI 失敗の修正とレビュー指摘の修正は、合わせて最大3回とする。コードを変更する修正では、commit 後・push 前に全検証を1回再実行し、失敗したら push しない。

全検証が成功し、remote head が検証した head と一致する場合は、`commands/task.md` Phase 2 Step 3 の形式で `full_validation_evidence` を作り、merge 経路へ渡す（それ以外は `none`）。`validated_base_sha` は latest `origin/main` とする。

#### `patch-merge` の場合

Phase 2 で読んだ `origin/main` 版の `commands/patch-merge.md` を `caller_mode: patch` と `full_validation_evidence` で実行する。

- `merged`: Phase 4 へ進む。
- `review_required`: ユーザーに確認せず、下記「`review-merge` の場合」へ進む。
- `ci_failed`: 承認済みプランの範囲で直せる失敗なら、修正・`/git-commit`・`check-delivery-snapshot.sh` の `OK` 確認・同じ PR ブランチへの push を行い、新しい SHA で再実行する。範囲外の修正や外部障害なら、merge せず停止して報告する。
- `stopped`: merge せず停止して報告する。

#### `review-merge` の場合

`commands/review-merge.md` を `git -C "<toolkit_root>" show origin/main:components/commands/review-merge.md` で読み（取得できなければ停止して報告する）、`commands/task.md` Phase 3 の「ループ（最大3回）」と同じ規則で実行する。違いは次のとおり。

- 入力は `caller_mode: patch`、`issue: none`、`parent_issue: none`、`approved_plan: <承認済みプラン>` とする。
- 修正 commit は `/git-commit`（`issue_number=none`）で作る。
- サブエージェントとして起動されたなどの理由でレビューを実行できない場合は、merge せず PR の URL を返す。

一度この経路に入ったら `patch-merge` へは戻らない。PR 作成後に `docs/` の変更が必要と分かった場合は、merge せず停止し、`/task` での対応が必要だと報告する。

---

### Phase 4: 報告

merge せずに終了する場合も、repository root が `.claude/worktrees/` を含まなければ `git checkout main` で main に戻る（`/work` が stash を作業ブランチ上へ復元しないため）。未 commit の変更があれば切り替えずに報告する。

`/patch` が終了したら、ユーザー向けの最終応答に以下を必ず含める。`/work` から呼ばれた場合も、cleanup 後にユーザーへ返す最終応答に掲載する。

- 変更内容サマリ
- 全検証の結果
- PR URL
- merge 経路（`patch-merge` / `review-merge`）と選ばれた理由。レビューした場合は回数・判定・non-blocking 指摘
- CI の結果、merge commit SHA、ローカル `main` の状態。検証手段がなかった場合は「検証手段なし」と書く
- 未 merge の場合は、その理由と次に取れる手
- ログ追記の件数と見出し（なければ `none`）

---

## エスカレーション（patch → task）

patch フローの前提は「軽微・局所・追跡不要」である。
Phase 1 の実行中、または Phase 2 の判定で **この前提が崩れた** と分かった場合、task フローに引き継ぐ。引き継ぎは PR を作成する前に限る。

前提が崩れる典型例（これに限らず、判断の根拠として使うこと）:

- docs への追加・変更・削除が必要になった
- 変更範囲が当初想定より大幅に広がった（複数ファイル・複数機能にまたがるなど）
- 変更の影響や副作用が読み切れず、正式なレビュー・追跡が必要と判断した
- ユーザーから追加指示があり、スコープが patch の範囲を超えた

**引き継ぎ手順:**
1. 未コミット変更がある場合: `/git-commit` を実行する
    - パラメータ: `issue_number=none`, `allowed_types=[fix, refactor, chore, style, test, docs]`
2. ユーザーに報告: 「patch フローの前提（軽微・局所・追跡不要）が崩れたため task フローに切り替えます。理由: <実際のエスカレーション理由>」
3. `${TEMPLATES_DIR}/issue.md` をもとに issue のドラフトを作成する
    - 「/patch で実施済みの変更」と「追加スコープ（エスカレーション理由）」を必ず記載する
    - **issue のタイトル・本文は英語で記述する**
    - `/work` G-2 に従い、ドラフトと作成先の GitHub repository を一緒に承認してもらう。直前に対象を再確認してから `gh issue create --repo <承認済み repository>` で作成する
4. `commands/task.md` を Read し、Phase 1 Step 2（プラン案策定）から継続する
    - ブランチは再利用する（`patch/<slug>` のまま進む）
    - ゲートは通過済みとして扱う
    - Step 1（現状調査）は完了済みとして扱う
