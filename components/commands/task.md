# /task

このファイルは `commands/work.md` から Read されることを前提とした、docs 変更を伴う issue-specific implementation workflow です。通常の単一 issue と、`/task-manager` が起動する delegated worker は同じ実装契約を使います。ゲート確認・project-wide context・stash 管理は work.md が担います。

- 想像・憶測は一切禁止
- **Phase 1（Step 3 の実装）中の承認済みプランからの逸脱は事後報告ではなく、停止して再承認を得る**（Step 3.0）。Phase 2 以降とリポジトリ外操作の異常は「停止して報告」（「Phase 2 以降・リポジトリ外操作の異常時」節）
- すべての判断は docs/.ai/repo.profile.json および docs の記述に基づく
- **Phase 1 Step 3 で更新してよいドキュメントは L3 per-file doc（`docs/L3_implementation/<source-path>.md`）のみ** — それ以外のドキュメント（README.md・その他 docs/*）の更新は Step 3 では一切行わず、Phase 2 Step 2 の `/docs-sync` が担う
- **AI が提示するプランは「案」であり確定ではない** — ユーザーの承認を得て初めて確定する
- 全ての作業は issue と紐づく（issue がない場合は自動生成する）
- ワークフローは 3 フェーズで構成される

template 参照時の `TEMPLATES_DIR` は実行 agent に応じて決定する:
- Claude Code: `.claude/templates`
- Codex CLI: `.codex/templates`

```
Phase 1: 実装（コード変更を完結させる）
Phase 2: PR 本文・タイトルの準備（Step 1）→ ドキュメントの更新 = /docs-sync 自動実行（Step 2）→ PR の作成 = /git-pr 自動実行（Step 3）
Phase 3: 親エージェントによる Ready PR レビュー・merge → 最終報告
```

フェーズをまたいで遡ることはない（フェーズ内の Step を遡ることは許容）。

## 実行モード

### 通常モード

`/work` が単一 issue / 単一作業として委譲する。既存のユーザー gate をこの会話で直接扱い、Ready PR 作成後に Phase 3 のレビュー・merge ループを自分で実行してから終了する。この場合 `/task` を実行しているトップレベル agent が「親エージェント」である。

### delegated worker mode

`/work` → `/task-manager` が起動した issue worker として実行する。payload には accepted issue metadata、base SHA（起動時点の latest `origin/main`）、input position、complete project-wide context が必要。作業ブランチは事前作成されておらず、plan 承認後に worker 自身が共有 working tree 上で作成する。

- `/work` の preflight、repository profile、README、primary investigation doc、workspace/stash gate を再実行しない。
- `task.md`・`coding-*.md` は payload の絶対パス（`Command root`）から直接読む。cwd 相対の解決やファイルシステム探索はしない。
- handed-off evidence は routine reread しない。`missing evidence`、`stale evidence`、`base drift` を path・範囲・理由つきで記録した場合だけ shortest-path supplemental investigation を行う。
- Step 2 の plan を `/task-manager` へ返し `awaiting_plan_approval` で待つ。approval は対象 issue だけに適用する。
- plan 承認後、payload の `Base SHA`（= 共有 working tree の現在 HEAD、latest `origin/main`）から作業ブランチ `feat/<issue-number>-<slug>` を作成し、そのまま Step 3 へ進む。別 worktree は作らない（batch は1 issue ずつ直列に実装されるため共有 working tree で足りる）。
- approval 後は同じ worker が Step 3、tests、L3 per-file docs、Phase 2、`/docs-sync`、`/git-pr` まで継続する。
- `/git-pr` には Ready PR を作成させる。Draft PR で停止しない。
- Ready PR handoff を `/task-manager` へ返して `awaiting_pr_approval` で待ち、自分ではレビュー起動・merge・ローカル main 取り込み・parent cleanup・stash restoration を行わない。Phase 3 のレビュー・merge ループは親エージェント（`/task-manager`）が実行し、修正が必要な場合は同じ worker が指摘つきで再開される。
- 全 delegated worker は、Ready PR の final remote head を確定してから、approved final validation plan の full suite を **issue につき1回だけ** 実行する。base は payload の `Base SHA`（latest `origin/main`。handoff 直前に依然として latest であることを確認する）。全 command が成功した場合だけ head/base SHA に束縛した validation evidence を handoff に含める。
- replacement worker は approved plan、既存 evidence/state、作業ブランチの有無を引き継ぐ。

## ソースコード修正時の注意点
ソースコードを修正する場合は、修正前に対象ファイルの言語に応じたコマンドを Read し、記載された原則を適用すること:
- Python (.py): `commands/coding-py.md`
- JavaScript (.js): `commands/coding-js.md`
- TypeScript (.ts): `commands/coding-ts.md`
- React (.jsx): `commands/coding-js.md` → `commands/coding-react.md`
- React + TypeScript (.tsx): `commands/coding-ts.md` → `commands/coding-react.md`
- Next.js（`next` dependencyまたはNext.js configで判定）: 上記に加えて `commands/coding-nextjs.md`
- Shell script (.sh): `commands/coding-sh.md`
- その他の言語: `commands/coding-general.md`

---

## ワークフロー

issue・label・PR の書き込みと push は、通常モード・delegated mode ともに `commands/work.md` G-2 の「GitHub・push の確認結果」（実行直前確認の契約）に従う。plan 承認後に `verify-session-approved.sh` が配送先スナップショットを固定し、操作する担当が各リモート書き込み（`/git-pr` の push・PR 作成、Phase 3 の修正 push）の直前に `check-delivery-snapshot.sh` で現在値と機械的に比較する。この確認結果は Step 2 のプラン項目ではない。Phase 3 の担当には承認済みプランと、同じ session のスナップショットを引き継ぐ。

### Phase 1: 実装

#### Step 0: issue の確認（必須）

- /patch からのエスカレーションの場合:
    - patch.md 側で issue が作成済みのため、その issue 番号を引き継ぐ
    - `gh issue view <番号> --json title,body` で内容を確認する
    - Step 1 はスキップして Step 2 へ進む

- ユーザーが issue 番号を伝えた場合（`/work #N` 形式を含む）:
    - `commands/new-issue.md` は Read しない
    - `gh issue view <番号> --json title,body` で内容を確認する
    - 以降その issue を作業の起点とする

- issue 番号が伝えられていない場合:
    - issue は Step 2 のプラン案へのユーザー承認（確定）後に自動作成する
    - ここでは何もせず Step 1 へ進む

以降、全てのコミットメッセージに `#<issue番号>` を含める。

#### Step 1: 現状調査の引き継ぎと補完

- work.md の現状調査結果を引き継ぐ
- `docs/.ai/repo.profile.json` および `docs/L3_implementation/specification_summary.md` は work フェーズで既に Read 済みのため、再度 Read しない
- Step 2（プラン案策定）に必要な情報が不足している場合のみ、差分を調査・補完する
- 未確認事項が残る場合はユーザーに報告し、確定するまで Step 2 に進まない
- delegated worker mode では project-wide handoff を引き継ぎ、issue-specific な不足だけを補完する。再読理由と supplemental evidence を plan に記録する
- 対象 repository が詳細 docs の配置やディレクトリ内 README の扱いを定めている場合は、その方針と正本を変更対象の調査・プランに含める。
- README.md・索引・一覧などの docs 更新は Phase 2 Step 2 の `/docs-sync` の責務であり、plan の変更対象に含めない。plan に含める docs は、変更対象ファイルに対応する L3 per-file doc（次項）だけである。
- 変更対象ファイルが確定したら、各ファイルに対応する L3 per-file doc を確認し、存在する場合は必ず Read する:
    - 対応パス: `docs/L3_implementation/<変更対象ファイルのパス>.md`（例: `commands/task.md` → `docs/L3_implementation/commands/task.md`）
    - L3 per-file doc はファイルの現状スナップショットと設計意図を記録したもの
    - 存在する場合: Read して設計意図・現状仕様を把握してから Step 2 へ進む
    - 存在しない場合: スキップ（Step 3.2 で新規作成する）

※ 事実が確定できない場合、ユーザーに理由を報告し、提案を提示して判断を仰ぐ

#### Step 2: プラン案策定（必須・スキップ不可）
AI が提示するのはプラン「案」であり、確定ではない。ユーザーの承認（または修正指示を反映した再提示への承認）で初めて確定する。以下を含む作業プラン案を作成する:

- 完了条件
- ユーザー決定事項（ユーザーが対話の中で明示的に選んだ方法・方針・範囲。選択肢と選択結果をそのまま記録する。なければ `none`）
- 変更前 / 変更後の状態（Before / After）
- 変更対象（最小単位。Phase 1 で更新する実装・テスト・L3 per-file doc のみ。README.md・その他 docs/* は含めない）
- 想定される影響とリスク
- 検証方法（成功条件。CI と共有する検証の入口を使う。repo profile の `commands["test:ci"]` があれば、テスト・lint・ビルド確認の全グループを実行するコマンドとして採用する。未定義なら CI の検証コマンドを全件含め、ワークフローがなければ repo profile の test コマンドを使う。環境構築・依存導入・公開のコマンドはローカル検証に含めない）
- ロールバック方針
- 利用ツール（Phase 1 の承認範囲）:
    - `tool:git_write`（git add / commit / switch / branch 等） — 必須
    - `tool:gh_label_write` — 必須（新規ラベル作成の承認範囲。作成しない場合も列挙する）
    - `tool:gh_issue_write` / `tool:gh_pr_write` / 親 chain / ログ追記先は plan にも session-approved にも含めない。session-approved は Phase 1 Step 3 のガードだけで、Phase 2 以降はその責務外である
- 新規作成ファイル（絶対パス）— プラン本文で言及した実装ファイル・テストファイルを漏れなく転記する
- 編集ファイル（絶対パス）— 同上
- タスクリスト（以下を必ず含む）
    - 作業ブランチの作成（feat/change/fix/test/chore-<slug>）
        - /patch からのエスカレーションの場合はブランチ再利用（新規作成しない）
    - 実行手順（順序付き）
    - テストケースの作成/更新
    - テストの実行

Phase 2 以降の固定動作（親 chain の close、GitHub・push の確認、`/docs-sync`、PR 作成、ログ追記）は plan の承認対象ではなく、各 Phase の定義に従う。

親がユーザーに承認を提示する応答には、`commands/work.md` の「Slack 通知に渡す状態」に従って承認待ちを記載する。delegated worker の plan と Ready PR は親へ引き渡し、worker の完了通知は記載しない。

※ Step 3 実行前に調査結果・作業プランをユーザーに提示し、明確な許可を得ること（必須）。delegated worker mode は `/task-manager` に plan を返し、同 workflow が issue-specific approval を relay する

ユーザーから OK が出た場合、以下の順序で進める（対象 issue 番号 N は commit・コメント・PR で使う。session-approved には含めない）:
    - **issue が未作成の場合**（Step 0 で issue 番号がなかった場合）:
        - `commands/new-issue.md` を Read し、**Step 4〜Step 5 のみ**実行して issue を作成する
            - 現在の GitHub repository（`gh repo view` で観測し `--repo` で固定する。スナップショットは未作成）と新規ラベル作成の承認範囲を委譲先に渡す。issue の本文を作る際は `/work` G-2 の「GitHub・push の確認結果」とその根拠を除く
            - Step 1〜3（アイデア捕捉・明確化・スコープ判定）はスキップする（確定済みプランの内容で代替）
            - Step 4 のドラフトは作業プランの内容（完了条件・背景・変更対象・検証方法）を `${TEMPLATES_DIR}/issue.md` の各セクションに英語で埋めて作成する
            - Step 6（引き継ぎ案内）はスキップする
            - **issue 内容のユーザー確認は行わない**（プラン承認で確定済みのため）
        - 作成した issue 番号を以降の起点（N）とする
        - 注: この `gh issue create` は session-approved の対象外であり、通常の権限判定に従う（auto mode 運用では確認は出ない）
    - **issue が作成済みの場合**（ユーザーから issue 番号を受け取っていた場合）: Step 0 で確定した issue 番号を N とする
    - 以下の Bash コマンドで session-approved ファイルの正確なパスを解決する（`hooks/lib/session-paths.sh` が `hooks/lib/session-id.sh` の `session_id_resolve` を再利用して1行で絶対パスを返す。共有ファイル経由では取得しない — 複数セッション同時実行時の混線を避けるため。brace expansion や代入への command substitution をコマンド自体に含めないことで worktree 隔離セッションでの harness 拒否を避ける、issue #316）:
        - Claude Code: `bash .claude/hooks/lib/session-paths.sh session-approved`
        - Codex CLI: `bash .codex/hooks/lib/session-paths.sh session-approved`
        - 注: session-approved / session tmp は repository 別（`sessions/<sid>/<repo-key>/`）。repository root から実行する。repository を解決できない場合は exit 1 となるため、session-approved / session tmp を使う処理はスキップする（issue #515）

      出力された1行の絶対パスを以降 `SESSION_APPROVED_FILE` として扱う。コマンドが失敗した場合（hook が未実行でセッション ID が解決できないケース）はスキップして Step 3 へ進む。
    - 承認範囲ブロックを書く: Write ツールで `bash .claude/hooks/lib/session-paths.sh approved-scope`（Codex CLI は `.codex/...`）が返す絶対パスに、plan でユーザーが承認した Phase 1 の entry だけを1行1エントリで書く。許可される entry は `file:<絶対パス>`（新規作成・編集ファイル、Step 3.2 の L3 per-file doc）と、必須の `tool:git_write` / `tool:gh_label_write` のみ。相対パス・glob・リポジトリ外のパス・番号付き `tool:gh_*`・ログ追記先は書かない（検証スクリプトが固定テンプレートで追加する）
    - Write ツールで上記 `SESSION_APPROVED_FILE` に session-approved を作成する。内容は承認範囲ブロックと同じ entry（1行1エントリ）
    - 検証する: `bash .claude/scripts/verify-session-approved.sh`（Codex CLI は `.codex/scripts/...`。issue 番号は不要）を実行する。結果は1行で返る:
        - `OK`（exit 0）: 検証マーカー（`session-approved.verified`）が書かれる（承認範囲ブロックに `tool:git_write` がなければ追記する。Phase 2 以降の entry は追加しない）。hook はこのマーカーが有効な間だけ session-approved を参照する。同時に配送先スナップショット（GitHub の対象 repository・base branch・解決後の fetch/push URL・push 関連設定・タグとサブモジュールの有無）が `session-paths.sh delivery-snapshot` のパスに read-only で固定され、キー名だけの要約が stderr に出る。ユーザーへは Step 3 の開始前に、この要約（キー名と有無のみ。URL・タグ名・設定元パスは含めない）をチャットで報告する
        - `NG: ...`（exit 1）: 理由に従って session-approved を Write で書き直し、再実行する。最大 3 回で、各回の結果を短く報告する
        - `STOP: ...`（exit 3）: 3 回連続 NG、承認範囲ブロック自体が不正、またはリポジトリ外のパスが必要な場合。作業を止めて報告し、plan の変更は Step 2 から再承認を得る
        - exit 2（環境・入力不備）: スキップせず報告する
    - 注: マーカーは検証スクリプトだけが書く（直接 Write すると hook が block する）。マーカー検証後の session-approved は write-once で、書き換えると hook は参照をやめて確認プロンプトに戻る。session-approved と承認範囲ブロックは Phase 1 の実装範囲だけを表し、Phase 2 以降（`/docs-sync`・`/git-pr`・Phase 3）はこれらを変更せず、拡張も必要としない。Phase 2 の開始時に `verify-session-approved.sh release` でマーカーを外し、Phase 1 のガードを終了する（配送先スナップショットは残る）。Phase 1 の実装中に範囲を広げる必要が生じた場合は Step 3.0 に従う（session-approved を Write で書き直す手順はない。再承認後は `amend` を使う）。
    - **issue が元から作成済みだった場合のみ**: `/work` G-2 の「GitHub・push の確認結果」とその根拠を除いた調査結果・作業プランを対象 issue にコメントする（`gh issue comment <N> --repo <観測済み repository>`）。今回新規作成した場合は Step 4 のドラフトが既に内容を含むため追記不要
    - 通常モードでは approved plan の作業ブランチを作成または切り替える。delegated worker mode でも、plan 承認後に payload の `Base SHA`（共有 working tree の現在 HEAD、latest `origin/main`）から作業ブランチ `feat/<issue-number>-<slug>` を作成する（別 worktree は作らない）
    - 作業ブランチ切替後、Claude Code だけが Git の返した branch name を使い、`/rename <作業ブランチ名>` と同じ結果になるよう更新する。Codex CLI はスキップし、失敗しても実装を止めない:
      ```bash
      branch_name=$(git branch --show-current)
      bash .claude/scripts/rename-thread.sh "$branch_name" || true
      ```
    - Step 3 へ進む

ユーザーから質問や変更があった場合:
    - ユーザーの質問・変更に対応する

#### Step 3: 実行（実装のみ）
この Step の責務は実装である。更新してよいドキュメントは 3.2 の L3 per-file doc のみで、README.md・その他 docs/* は一切更新しない（Phase 2 Step 2 の `/docs-sync` の責務）。

3.0 逸脱時の停止規則（Phase 1 の実装中のみ有効。Phase 2 以降には適用しない）:
    - 承認済みプランの**方法・スコープ・完了条件**のいずれかに従えない、または従わない方が良いと判断した場合は、実装を止めてユーザーに報告し、ユーザーの再承認を得てから続ける。session-approved は Write で書き換えない（write-once）。再承認後は、変更後のプランを提示し直して新しい作業範囲を確定し、新しい承認範囲ブロックを Write ツールで書いたうえで `bash .claude/scripts/verify-session-approved.sh amend`（Codex CLI は `.codex/scripts/...`）を実行する。`amend` は承認範囲ブロックから session-approved を作り直して再検証し、配送先スナップショットを取り直す。`amend` はユーザーの再承認後にだけ実行し、hook の自動承認対象ではない（通常の権限確認に従う）。実装範囲に追加が必要なファイルはユーザーへの報告に含める。この規則は Phase 1 の実装範囲にだけ適用し、`/docs-sync` が見つける docs 更新は対象外である。事後報告で済ませない。
    - ユーザー決定事項（Step 2）に反する方法への変更も同様に停止対象とする。
    - 作業の規模・検証の難しさ・リスクの高さは、方法を黙って変更・代替する理由にならない。困難ならそのまま報告して判断を仰ぐ。
    - 完了条件の一部が満たせない場合も、満たしたことにせず未達として報告する。
    - ログ追記: 実装中にミスが発生した場合、または停止した場合は、`commands/work.md` の「ミス・停止ログへの自動追記（共有契約）」に従って、作業ブランチ上で該当ログへ追記する。merge 前の head は変えない。Phase 2 以降の異常は本規則ではなく「Phase 2 以降・リポジトリ外操作の異常時」節に従う。

3.1 作業プランに従って実装を行う

3.2 実装完了後:
    - 承認済みプランに従って検証する。PR 作成前に、完了条件を1項目ずつ「達成 / 未達 / 代替」に分類し、各項目の根拠（実行したコマンドと結果、対応する diff 箇所など）を記録する。未達・代替があれば Step 3.0 に従い停止して再承認を得る。生成物を出力するスクリプトを変更した場合は、生成物が最新かも確認する。変更に関係するテストだけで済ませず、承認済みプランの検証方法に含めた検証コマンドを全件、準備済みの環境で PR 作成前にローカルで実行する。実行できないコマンドは、理由を記録して「未達」または「代替」として扱う。
    - 実装レビューの確認を待たずに以下を実行する（L3 per-file doc 以外のドキュメントは更新しない）。追加修正が必要になった場合は同じ PR にコミットを追加する。
        - 変更した各ソースファイルに対応する L3 per-file doc を作成または更新する:
            - パス: `docs/L3_implementation/<変更したファイルのパス>.md`（例: `commands/task.md` → `docs/L3_implementation/commands/task.md`）
            - 内容: **現時点のスナップショット**（changelogや作業履歴ではない）
                - 目的・役割
                - 動作の概要と主要な判定ロジック・フロー
                - 重要な設計判断とその理由（なぜそうしたか — 非自明な選択に限る）
                - 統合ポイント（呼び出し元・呼び出し先）
                - 注意事項・既知の制限
            - 過去の経緯は「なぜ現在の設計になっているか」を説明する場合にのみ含める
            - 根拠コードへの参照を含める（例: `commands/task.md:42-100`）
        - `/git-commit` を実行する
            - パラメータ: `issue_number=<Step 0 で確定した issue 番号>`, `allowed_types=[feat, fix, refactor, chore, style, test, docs]`
        - 作業内容を対象 issue のコメントとして投稿する
        - ユーザー確認なしに即座に Phase 2 へ進む

---

### Phase 2: PR 本文の準備・ドキュメント更新・PR 作成

ガード:
- main ブランチ以外にいること
- `git log main..HEAD --oneline` の出力が 1 件以上あること（実装コミットが存在すること）
- ワークスペースがクリーンであること
    - Claude Code では `bash .claude/scripts/worktree-status.sh`、Codex CLI では `bash .codex/scripts/worktree-status.sh` の出力を使用する。ヘルパーは worktree 隔離セッションの current session manifest に記録された自己作成 symlink（完全一致または親ディレクトリ一致）のみを自動除外し、それ以外の差分はそのまま返す
    - 除外後もクリーンでない場合: `git stash push -m "task-phase2: auto stash"` で退避してから進む

#### Step 0. Phase 1 のガードの終了

ガード確認の直後に、`bash .claude/scripts/verify-session-approved.sh release`（Codex CLI は `.codex/scripts/...`）を実行する。検証マーカーだけが外れ、session-approved は以降参照されない。配送先スナップショットは残り、`check-delivery-snapshot.sh` はマーカーの有無に依存しない。実行できない・失敗した場合は報告して停止する（Phase 2 以降の異常として扱う）。

#### Step 1. PR 本文・タイトルの準備

セッション temp ディレクトリを特定する（`hooks/lib/session-paths.sh` が `hooks/lib/session-id.sh` の `session_id_resolve` を再利用して1行で絶対パスを返す）。`mkdir -p` の対象に変数参照を残すと `hooks/auto-approve-readonly.sh` が静的判定できず確認プロンプトに落ちるため、また brace expansion や代入への command substitution を含む解決ステップ自体が worktree 隔離セッションで harness に拒否されるため（issue #316）、CLAUDE.md の resolve-then-embed 規約に従い、解決ステップとリテラル値埋め込みを別の Bash 呼び出しに分ける。

解決ステップ（read-only）:
- Claude Code: `bash .claude/hooks/lib/session-paths.sh session-tmp-dir`
- Codex CLI: `bash .codex/hooks/lib/session-paths.sh session-tmp-dir`

出力された絶対パスを以降 `SESSION_TMP_DIR` として使用する。実行ステップでは変数ではなくリテラル文字列として埋め込む:
```bash
mkdir -p "<上記で得た絶対パス>"
```

- `${TEMPLATES_DIR}/pr.md` をもとに PR 本文を作成する。冒頭の `Deviations from the approved plan` には、承認済みプランからの逸脱・未達・代替を事実のみで書く（再承認を得たものも、その旨とともに記載する）。なければ `none`
- **PR のタイトル・本文は英語で記述する**
- PR タイトルの Conventional Commit type は PR 全体の主目的に基づき `feat` / `fix` / `refactor` / `chore` / `style` / `test` / `docs` から選び、primary implementation commit と同じ type にする
- PR タイトルの description は PR 全体の目的を英語で簡潔に表し、primary implementation commit の目的と整合させる
- PR に含まれる commit が 1 件か複数かにかかわらず、同じ PR タイトル形式を使用する
- `Specific docs sections to update` フィールドには、Phase 1 Step 1 の投資調査で `docs/L3_implementation/specification_summary.md` を読んだ際に確認済みのセクション見出し（`###`）の行範囲を `docs/L3_implementation/specification_summary.md:<line-range>` の citation 形式で書く（再度 Read して探し直さない）。対象箇所が複数ある場合は複数行に列挙する。投資調査でこの specification_summary.md セクションを特定していない場合のみ、ファイル名や説明文で代替する
- 以下のファイルを SESSION_TMP_DIR に書き出す:
    - `${SESSION_TMP_DIR}/pr-title.txt`: PR タイトル（形式: `<type>(#<issue番号>): <英語 description>`）
    - `${SESSION_TMP_DIR}/pr-body.md`: PR 本文（テンプレートを実際の値で埋めたもの）

#### Step 2. ドキュメントの更新（`/docs-sync` の実行）

Step 1 の完了後、追加変更の有無などをユーザーに確認せず、`/docs-sync` を必ず自動実行する（スキップしない）。

`/docs-sync` が停止または失敗として返った場合は処理を止め、ユーザーへ報告する（`/git-pr` は実行しない）。HARD STOP 時の `/init-docs` documentation-only mode によるドキュメント同期は `/docs-sync` が所有し、AI 判断で省略・代替せず必ず実行される（plan の承認対象ではなく固定動作）。部分完了・失敗時は「Phase 2 以降・リポジトリ外操作の異常時」節に従う。

#### Step 3. PR の作成（`/git-pr` の実行）

承認の範囲内なら、Step 2 の `/docs-sync` 完了後、ユーザー確認なしに即座に `/git-pr` を実行する（push → PR 作成まで完結）。`/git-pr` は push と PR 作成の直前に `check-delivery-snapshot.sh` を実行し、`OK` 以外なら書き込み前に停止して報告する（再承認は求めない）。スナップショットは session dir の非公開ファイルで、issue・PR・コミット・ログには転記しない。
Phase 3 へ進む。

delegated worker mode では Ready PR 作成後、issue number、approved plan、branch、base/head SHA、PR number/URL、changed source/test/docs、observable changes、design decisions、tests、risks/followups（Phase 2 で `task-phase2: auto stash` を作成した場合は stash 名と復元方法 `git stash pop` も含む）を implementation handoff として `/task-manager` へ返し、merge せず待機する。

全 delegated worker は handoff 前に remote head と自分の base を再取得する。base は payload の `Base SHA`（latest `origin/main`）であり、handoff 直前に依然として latest `origin/main` と一致することを確認する。remote head がローカルの検証対象 head と一致し、base が期待値と一致し、その head が base を含む場合に限り、approved final validation plan の exact full-suite commands を共有 working tree の作業ブランチ上で **issue につき1回だけ** 実行する。全 command が成功した場合だけ次を handoff に追加する。途中失敗、実行不能、head/base drift、targeted-only validation の場合は evidence を作らず、理由を通常の validation result として返す。

```text
full_validation_evidence:
  validated_head_sha: <full Ready PR remote head SHA>
  validated_base_sha: <full latest origin/main SHA>
  validation_scope: full
  validation_plan: <exact approved commands/plan>
  validation_outcome: success
```

親エージェント（`/task-manager`）は merge 前の検証として、この evidence を、head/base/plan SHA の厳密一致（current head と `validated_head_sha`、current latest `origin/main` と `validated_base_sha` の完全一致）を満たす場合にだけ再利用する。一致しない場合は evidence を使わず Phase 3 の merge 前検証に従う。通常モードは evidence 生成の対象外とする。

---

### Phase 3: 親エージェントによる Ready PR レビュー・merge

Ready PR 作成の通知を受けた**親エージェント**が、レビュー起動・修正・merge・ローカル main 取り込みを行う。

`/work` に由来する実行では、以下の `<PR>` に、承認済み repository と base・head を照合した完全な PR URL を使う。

- 通常モード: `/task` を実行しているトップレベル agent
  - サブエージェントを起動できない場合、またはそれ自身がサブエージェントとして起動された場合は、Phase 3 を実行せず Ready PR の handoff（PR URL、head SHA、issue、検証結果）を返して終了する。レビューと merge は、サブエージェントを起動できる親が `/review-merge` で行う。
- standalone: 既存 PR に対しては `/review-merge`（`commands/review-merge.md`）がこの Phase を親として実行する
- delegated worker mode: `/task-manager`（worker は Ready PR handoff を返して待機するだけで、この Phase を実行しない）
- 修正は既存 PR ブランチへの commit/push のみで行い、push の直前に `check-delivery-snapshot.sh` を実行して `OK` 以外なら push せず停止して報告する。PR の作り直しや `/git-pr` の再実行はしない（PR 番号・レビュー履歴・issue リンクを保つため）。通常モードでは親自身が修正する。delegated mode では `/task-manager` が同じ worker を指摘つきで再開して修正させる。

#### レビュー用サブエージェント

- 親は毎回**サブエージェントを新規コンテキストで起動**する。実装者の会話履歴・推論は渡さない。resume もしない。model override は指定しない。
- 渡す情報: PR 番号・URL、レビュー対象の full head SHA、issue 番号、承認済みプラン（完了条件・方法・ユーザー決定事項）、本節のレビュー観点と判定フォーマット。
- 親は上記以外の評価を誘導し得る情報（「既知の逸脱」「問題ない」「意図的」等の注記、結論や期待する判定の示唆）をレビュアーの入力に加えない。逸脱がある場合は PR 本文の `Deviations from the approved plan` に事実として書き、レビュアーは PR 本文と diff から自分で確認する。
- レビュアーは read-only とする。`gh pr diff`・`gh pr view`・`gh pr checks` と repo の docs/コードの Read だけを行い、編集・commit・push・merge・PR/issue への書き込みはしない。
- レビュアーの入力にユーザーの個人情報・秘密情報を新たに含めない。

#### レビュー観点

1. issue の完了条件を満たしているか
2. 承認済みプランと一致しているか: 範囲を超えた変更がないこと、および承認済みの方法・ユーザー決定事項が置換されておらず、完了条件・プラン項目に未達や代替がないこと。PR 本文の `Deviations from the approved plan` が実際の diff と整合していること。未申告の逸脱は blocking
3. テスト・検証が十分か
4. docs / L3 per-file doc の同期が取れているか
5. `coding-*` 規約と repo の設計原則に沿っているか（command / skill が実行環境固有のツール名を使わず、能力と状況で記述されていることを含む）
6. セキュリティ・プライバシー: diff・PR 本文・コミットメッセージ・docs・テスト・ログに、個人情報（氏名・メールアドレス・ユーザー固有の絶対パス・ホームディレクトリ名）や秘密情報（トークン・API キー・認証情報）が含まれていないか。見つかった場合は**常に blocking** とする。指摘では該当箇所（ファイルと行）だけを示し、値そのものを引用しない。

#### 判定フォーマット

```text
verdict: approve | changes_requested
reviewed_head_sha: <full sha>
criteria:   # 必須。6観点すべてについて1行ずつ
  1_completion: <ok|ng> <確認結果1行>
  2_scope: <ok|ng> <確認結果1行>
  3_tests: <ok|ng> <確認結果1行>
  4_docs: <ok|ng> <確認結果1行>
  5_conventions: <ok|ng> <確認結果1行>
  6_security_privacy: <ok|ng> <確認結果1行>
findings:   # changes_requested の場合のみ
  - severity: blocking | non-blocking
    file: <path>:<line>
    issue: <問題>
    suggestion: <修正案>
```

- blocking が1件でもあれば `changes_requested`。non-blocking のみなら `approve` とし、PR コメントに残すだけで修正は要求しない。
- `criteria` の6行は必須。1つでも欠落・空欄の出力は形式不正とする（レビュー形骸化の防止）。`ng` の観点には対応する finding が必要。
- 形式不正の出力は1回として数え、`changes_requested`（理由: 形式不正）として扱う。
- `reviewed_head_sha` が現在の PR head と異なる場合は無効とし、レビューをやり直す（回数に数えない）。ただしこの無効判定の再試行は連続2回までとし、3回連続で無効なら merge せず停止して理由を報告する。

#### ループ（最大3回）

1. `gh pr view <PR> --json headRefOid` で head SHA を取得し、レビューを起動する（1〜3回目）。
2. `approve` → merge へ進む。
3. `changes_requested` → blocking の指摘を修正し（必要なら L3 per-file doc も更新）、`/git-commit` → 同じ PR ブランチへの push を行い、次回のレビューへ戻る。`/work` に由来する実行では、承認済みの remote・完全な送信先 ref・タグとサブモジュールの扱いを `/git-pr` Step 5 と同様に明示する。
4. 3回目でも `approve` にならなければ、**merge せず**終了する。3回目が `approve` でも、merge 前に head が `reviewed_head_sha` からずれていた場合は、追加レビューを行わず merge せずに停止して報告する。通らなかった理由（最終回の blocking 指摘と各回の要約）、PR URL、ブランチ、ユーザーが取れる次の手を最終報告に明示する。

#### merge とローカル main 取り込み（approve 時のみ）

1. `gh pr view <PR> --json state,mergeable,headRefOid` と `gh pr checks <PR>` で、PR が open・mergeable であることを確認する。head が `reviewed_head_sha` と異なる場合は merge せず、レビュー回数が残っていればレビューへ戻し（回数に数える）、残っていなければ停止して報告する。
   - CI check が存在する場合は**全 check が success** であることを必須とする。failure があれば merge せず、修正ループへ戻す（レビュー回数が残っている場合）か、残っていなければ停止して報告する。pending / in_progress の check がある場合は merge せず、完了まで待機して再確認する。待機には上限（数十分程度）を設け、超えたら merge せず停止して報告する。push 直後は check が未登録で `gh pr checks` が0件を返すことがあるため、0件でも `.github/workflows/` にワークフローが存在する場合は数分待って再確認し、それでも0件なら merge せず停止して報告する。ローカルテストでの代替は、ワークフローが存在せず CI check が1つも存在しない場合に限り、repo の test コマンド（`docs/.ai/repo.profile.json`）を実行して全成功を確認する。CI が失敗した PR をローカルテスト成功で merge してはならない。
2. `gh pr merge <PR> --squash --match-head-commit <reviewed_head_sha>` を実行し、`gh pr view <PR> --json state,mergedAt` で MERGED を確認する。force push・branch protection の回避・最新 main の自動 conflict 解決は行わない。conflict・merge 失敗の場合は merge せず理由を報告して終了する。
3. ローカル main へ取り込む。repository root が `.claude/worktrees/` を含む場合は checkout せず `git fetch origin` のみ行う。それ以外は `git checkout main && git pull --ff-only origin main` を実行する。Phase 3 は stash を作らず、作業ツリーの状態を決める責務を持たない（dirty の扱いは `/work` のゲートが所有する）ため、dirty を理由に停止しない。取り込みの失敗は想定外（フロー上の不具合を示す）であり、その場合も停止せず「merge 済み・ローカル main 未同期」と実行すべきコマンド（`git checkout main && git pull --ff-only origin main`）を報告するだけにする。
4. 作業ブランチの削除は行わない（破壊的操作禁止）。
5. merge 成功後、`commands/close-issue.md` を issue 番号で実行する（`/work` 経由ではなく直接呼ぶ）。close 直前に `gh api repos/:owner/:repo/issues/<N>/parent` で親・祖先の番号を解決し（read のみ）、その番号だけを close-issue に渡して close する。確認は挟まない。delegated mode では `/task-manager` が各 issue の merge 後に呼ぶ。close-issue の失敗・未 close は merge 結果に影響せず、最終報告 G に事実のまま含める。merge していない場合は呼ばない。

---

### Phase 2 以降・リポジトリ外操作の異常時（停止して報告）

Phase 2 以降は固定の workflow 定義に従う。Step 3.0 の再承認規則は Phase 1 の実装中だけに適用し、ここには適用しない。

- Phase 2・Phase 3 で異常が起きた場合（`/docs-sync` の停止・失敗、HARD STOP 時のドキュメント同期の部分完了・失敗、`/git-pr` の失敗、検証 NG、承認済みの remote・ref・送信範囲からの逸脱、merge・CI の失敗など）は、再承認を求めず、処理を止めて事実をユーザーへ報告する。
- リポジトリ外の操作が必要になった場合も、実行せず停止して報告し、ワークスペース統括レベルの委譲（各リポジトリ専属エージェント経由）で行うようユーザーへ案内する。
- リモート書き込み（`/git-pr` の push・PR 作成、Phase 3 の修正 push）の直前に `check-delivery-snapshot.sh` が `OK` 以外を返した場合（配送先の不一致、スナップショットなし、scope 不一致）も、再承認を求めず停止して報告する。出力はキー名だけで、値は表示・転記しない。
- 停止・ミスは `commands/work.md` の「ミス・停止ログへの自動追記（共有契約）」に従って記録する。

---

### Phase 3 最終報告

先頭（A の前）に「承認済みプランからの逸脱・未達項目」を置く。なければ `none`。逸脱は完了報告の中で最初に伝える。以下 A〜H は従来どおり。

A. 実装したファイル（テストを除く）
B. 作成/更新したテスト
C. テストの実行結果
D. issue URL
E. PR URL（/git-pr により公開済み）
F. レビュー回数と各回の判定（non-blocking 指摘を含む）
G. merge 結果（merge commit SHA とローカル main 取り込み結果）と close-issue の結果（close した issue（親を含む）、保留した親（open な兄弟、または未達・判定不能・なしの完了条件）、未 close とその理由）。未 merge の場合はその理由。ローカル main 取り込みが失敗した場合は「merge 済み・ローカル main 未同期」と実行すべきコマンド
H. Phase 2 で `task-phase2: auto stash` を作成した場合のみ: stash 名と復元方法（`git stash pop`）。この stash は `/work` の stash（`work-gate: auto stash`）とは別物で、自動復元されない

I. ログ追記: 今回の実行でミス・想定外の停止を `log_ai_mistakes.md` / `log_workflow_stops.md` に追記した場合は件数と見出し、追記できなかった事象（作業ブランチが無い場面など）は事実のまま。なければ `none`

delegated worker mode の worker は A〜E（該当時は H を含む）を含む handoff を返して終了する。F・G は親エージェント（`/task-manager`）が報告する。
