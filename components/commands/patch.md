# /patch

このファイルは `commands/work.md` から Read されることを前提とした、docs 変更を伴わない軽微な修正専用のワークフローです。ゲート確認・ルーティング判定・stash 管理は work.md が担います。

- issue 不要 / PR 不要 / docs-sync 不要
- branch + commit → ユーザーが main へマージ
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
- 変更対象ファイルが確定したら、各ファイルに対応する L3 per-file doc を確認し、存在する場合は必ず Read する:
    - 対応パス: `docs/L3_implementation/<変更対象ファイルのパス>.md`（例: `commands/patch.md` → `docs/L3_implementation/commands/patch.md`）
    - 存在する場合: Read して設計意図・現状仕様を把握してから Step 2 へ進む
    - 存在しない場合: スキップ（patch フローは L3 per-file doc を作成しない。docs 変更が必要になった場合は task フローへエスカレーションする）

#### Step 2: プラン確認（必須・スキップ不可）

以下を提示してユーザーの明確な許可を得る:

- 変更内容サマリ
- GitHub・push の確認結果: `/work` G-2 の共有契約に従う。通常の patch はリモート書き込み予定なしと明記し、task へ移行した場合は task の実行直前確認（`/work` G-2）に従う。
- 利用ツール: `tool:git_write`（git add / commit / stash / checkout 等）
- 新規作成ファイル（絶対パス）
- 編集ファイル（絶対パス）
- **ログ追記（毎回、最終項目として必ず提示する）**: 「ミスが起きたら `docs/L2_development/log_ai_mistakes.md` に、想定外の停止が起きたら `docs/L2_development/log_workflow_stops.md` に追記します」。この項目の承認が追記の承認を兼ねる。契約の正本は `commands/work.md` の「ミス・停止ログへの自動追記（共有契約）」

ユーザーから OK が出た場合:
    - 以下の Bash コマンドで session-approved ファイルの正確なパスを解決する（`hooks/lib/session-paths.sh` が `hooks/lib/session-id.sh` の `session_id_resolve` を再利用して1行で絶対パスを返す。共有ファイル経由では取得しない — 複数セッション同時実行時の混線を避けるため。brace expansion や代入への command substitution をコマンド自体に含めないことで worktree 隔離セッションでの harness 拒否を避ける、issue #316）:
        - Claude Code: `bash .claude/hooks/lib/session-paths.sh session-approved`
        - Codex CLI: `bash .codex/hooks/lib/session-paths.sh session-approved`
        - 注: session-approved は repository 別（`sessions/<sid>/<repo-key>/`）。repository root から実行する。repository を解決できない場合は exit 1 となるため、session-approved を使う処理はスキップする（issue #515）

      出力された1行の絶対パスを以降 `SESSION_APPROVED_FILE` として扱う。コマンドが失敗した場合（hook が未実行でセッション ID が解決できないケース）はスキップして Step 3 へ進む。
    - 承認範囲ブロックを書く: Write ツールで `bash .claude/hooks/lib/session-paths.sh approved-scope`（Codex CLI は `.codex/...`）が返す絶対パスに、プランでユーザーが承認した entry だけを1行1エントリで書く。許可される entry は `tool:git_write` と、新規作成・編集ファイルの絶対パス（`file:/abs/path/to/file.md`）のみ。相対パス・glob・リポジトリ外のパスは書かない
    - Write ツールで上記で取得したパスに session-approved ファイルを作成する。内容は承認範囲ブロックと同じ entry（1行1エントリ）
    - 検証する: `bash .claude/scripts/verify-session-approved.sh`（Codex CLI は `.codex/scripts/...`。issue 番号は不要）を実行する。`OK` なら検証マーカーが書かれ、hook がこの session-approved を参照する。`NG: ...` は理由に従って session-approved を Write で書き直して再実行する（最大 3 回）。`STOP: ...` と exit 2 は作業を止めて報告する（詳細は `commands/task.md` Phase 1 Step 2）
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
- 変更を実施する（ユーザー確認不要）
- 実行中にミスが発生した場合、または停止した場合は、`commands/work.md` の「ミス・停止ログへの自動追記（共有契約）」に従って、`patch/<slug>` 上で該当ログへ追記し、通常の commit に含める
- コミットは複数回でも可。各コミットで `/git-commit` を実行する
    - パラメータ: `issue_number=none`, `allowed_types=[fix, refactor, chore, style, test, docs]`
    - 注: patch フローは新機能追加を行わないため `feat` は許可しない

---

### Phase 3: 報告

最後のコミットの後、`bash .claude/scripts/verify-session-approved.sh release`（Codex CLI は `.codex/scripts/...`）で Phase 1 のガードを終了する。失敗した場合は報告に含める。

main に戻る前に `git branch --show-current` で実際の patch ブランチ名を取得し、`git checkout main` で main に戻る。

`/patch` が正常に完了したら、ユーザー向けの最終応答に以下を必ず含める。`/work` から呼ばれた場合も、cleanup 後にユーザーへ返す最終応答に掲載する。

- 変更内容サマリ
- ユーザーが実行する取り込み手順。`patch/<slug>` は取得したブランチ名に置き換え、コピーして実行できるコードブロックで提示する。
    ```bash
    git checkout main
    git merge --ff patch/<slug>
    git push origin main
    git branch -d patch/<slug>
    ```

---

## エスカレーション（patch → task）

patch フローの前提は「軽微・局所・追跡不要」である。
Phase 2 の実行中に **この前提が崩れた** と判断した場合、task フローに引き継ぐ。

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
