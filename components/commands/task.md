# /task

このファイルは `commands/work.md` から Read されることを前提とした、すべての実装に使う issue-specific implementation workflow です。変更の規模や docs 変更の要否では分岐しません。通常の単一 issue と、`/task-manager` が起動する delegated worker は同じ実装契約を使います。ゲート確認・project-wide context・stash 管理は work.md が担います。

- 想像・憶測は一切禁止
- **Phase 1（Step 3 の実装）中の承認済みプランからの逸脱は事後報告ではなく、停止して再承認を得る**（Step 3.0）。Phase 2 以降とリポジトリ外操作の異常は「停止して報告」（「Phase 2 以降・リポジトリ外操作の異常時」節）
- すべての判断は docs/.ai/repo.profile.json および docs の記述に基づく
- **Phase 1 Step 3 は実装のみ（コード・テスト・コード内 Why コメント）を行い、`docs/*` および `README.md` は一切編集しない** — すべての `docs/*`・`README.md` の投影更新は Phase 2 Step 2 の `/docs-sync` が担う
- **AI が提示するプランは「案」であり確定ではない** — ユーザーの承認を得て初めて確定する
- 全ての作業は issue と紐づく（issue がない場合は自動生成する）
- ワークフローは 3 フェーズで構成される

template 参照時の `TEMPLATES_DIR` は実行 agent に応じて決定する:
- Claude Code: `.claude/templates`
- Codex CLI: `.codex/templates`

Phase 1 で使う Playbook（進め方）と、Phase 1・Phase 3 の修正で使う原則（設計判断の基準）も同じ方式で参照する。選び方と運用規則の正本は `principles/INDEX.md` であり、ここには複製しない:
- Claude Code: `.claude/principles/INDEX.md`（Playbook は `.claude/playbooks/`）
- Codex CLI: `.codex/principles/INDEX.md`（Playbook は `.codex/playbooks/`）
- delegated / container worker: `<Command root>/../principles/INDEX.md`（Playbook は `<Command root>/../playbooks/`）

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
- Step 2 の内部プラン全文と提示用の要約を `/task-manager` へ返し `awaiting_plan_approval` で待つ。approval は対象 issue だけに適用する。
- plan 承認後、payload の `Base SHA`（= 共有 working tree の現在 HEAD、latest `origin/main`）から作業ブランチ `feat/<issue-number>-<slug>` を作成し、そのまま Step 3 へ進む。別 worktree は作らない（batch は1 issue ずつ直列に実装されるため共有 working tree で足りる）。
- approval 後は同じ worker が Step 3（実装・テスト・コード内 Why コメント）、Phase 2、`/docs-sync`、`/git-pr` まで継続する。
- `/git-pr` には Ready PR を作成させる。Draft PR で停止しない。
- Ready PR handoff を `/task-manager` へ返して `awaiting_pr_approval` で待ち、自分ではレビュー起動・merge・ローカル main 取り込み・parent cleanup・stash restoration を行わない。Phase 3 のレビュー・merge ループは親エージェント（`/task-manager`）が実行し、修正が必要な場合は同じ worker が指摘つきで再開される。
- replacement worker は approved plan、既存 evidence/state、作業ブランチの有無を引き継ぐ。

### container worker mode

`/task-manager` が `worker_runtime: container` で、コンテナ内に起動した worker として実行する（payload の `Role: container task-worker`）。delegated worker mode と同じ契約に従い、次の点だけが異なる。GitHub の認証情報はなく、`.git/config`・`.git/hooks`・`.claude/`・`.codex/`・`.agents/`・`.agent/`・`_agents/`・`_agent/`・`.gemini/` は読み取り専用である。Antigravity CLI（`agy`）の worker は、toolkit 資産とスクリプトに Codex CLI と同じ `.codex/` のパスを使う。plan が承認されるまで（Step 3.0 の再承認待ちを含む）は、リポジトリ全体が読み取り専用である。承認後の再開でも書き込めない場合は、回避せず `state: needs_decision` で報告する。

- project-wide context は渡されない。`commands/work.md` G-2 の調査（`docs/.ai/repo.profile.json` と `primary_docs.investigation` の絞り込み読みなど）を自分で行う。`/work` の preflight と workspace/stash gate は行わない。
- payload が `Issue: none` の場合は、`Work request` を作業の起点とする。issue は親が plan 承認後に作成し、番号を渡す。提示用の要約に、承認後に issue を作成することを書く。渡された番号をブランチ名・commit・PR 文面に使う。番号がないまま承認が届いた場合は、実装せず `state: needs_decision` で返す。
- 各回答は1回の実行の最終出力として返す。質問や承認待ちでは、推測で進めずその時点で回答を終える。同じ会話が再開される。
- plan の承認前は pending にも書き込めない。記録すべきミスや停止があれば、`log_entries` に事実を書いて返し、親に保存を任せる。
- plan には Step 2 の内部プランの全項目と提示用の要約を含め、`state: awaiting_plan_approval` を付ける。Step 3.0 の停止は `state: needs_decision` とし、理由と選択肢を返す。
- 承認の通知に最終プランが付いている場合は、それを承認済みプランとする。親が他の案の良い点を取り込んでいることや、土台が他の agent の案であることがある。自分が返した案との違いは逸脱ではない。最終プランどおりに実装できない場合だけ、Step 3.0 に従う。
- `approved-scope.txt`・`verify-session-approved.sh`・配送先スナップショット・会話名の更新は行わない（承認範囲の固定は親が行う）。承認後は作業ブランチの作成から始める。編集は承認された plan のファイルに限り、Step 3.0 と `/docs-sync` の範囲規則は同じく適用する。
- Phase 2 は Step 1〜2（PR 文面の準備と `/docs-sync`）まで実行する。push・PR 作成・`gh` は実行しない。
- 次の形式の短い handoff を返して終了する。ソース・差分・テスト出力の全文は含めず、失敗した検証だけ要点を書く。`pr_body` には `pr-docs-sync-result.md` の内容も含める。

```text
state: completed | failed
branch:
base_sha:
head_sha: <最後の commit>
changed_files:
validation: <実行した関連テストごとの結果>
deviations: <逸脱・未達 | none>
stash: <task-phase2: auto stash の名前と復元方法 | none>
log_entries: <`absorb` の出力（本作業・別作業の別、見出し、`issue_pr`、`held` の理由）と、自分が `add` で保存した記録の ID、保存できなかった事象の事実 | none>
pr_title:
pr_body:
```

- レビュー指摘や CI 失敗を渡されて再開した場合は、修正・関連テスト・ログの取り込み（Phase 3 の「修正時のログ」）・commit を行い、更新した handoff（PR 文面は変更がある場合だけ）を返す。

## テスト実行の規則（正本）

ホスト・コンテナのどちらでも、修正時も含めて同じ規則に従う。

- ローカルでは、変更に関連するテスト・lint だけを実行する。失敗したまま push しない。環境構築・依存導入・公開のコマンドは含めない。
- 全検証は CI に任せ、計画中も push 前もローカルで実行しない。CI の成功は merge の条件である。
- merge には対象 head の `ci-gate` 成功が必須。未導入時は PR 用のゲートを先に整備する。

## ファイルの読み方（正本）

どの実行モードでも、仕様（`commands/*.md`）・Playbook・原則・docs を読むときに従う。シェルの出力は途中で切れることがあり、切れた分の読み直しが重なるためである。

- 専用のファイル読み取りツールを使い、シェルの `cat`・`sed`・`head` では読まない。専用ツールがない環境だけは、許可を求めずにシェルの読み取り専用コマンドを使い、出力の上限に収まる範囲に分け、重複なく読む。
- 専用ツールがガードや権限で止められた場合や失敗した場合は、「専用ツールがない」に当たらない。シェルに切り替えず報告する。
- 同じ会話で読んだ内容は、Phase 1 から Phase 3 まで再利用し、読み直さない。`task.md`、`INDEX.md`、選んだ Playbook と原則、`docs/.ai/repo.profile.json`、`specification_summary.md` の既読の範囲を含む。
- 再読してよいのは、読んだ後に変更された場合、内容が会話に残っていない場合、未読の範囲が必要な場合だけである。必要な範囲だけを読む。

## ファイルの書き方（正本）

どの実行モードでも、Phase 1 から Phase 3 まで、リポジトリのファイルを作成・編集するときに従う。シェルでの編集は一時スクリプトを増やし、本文中のコマンド例を破壊的コマンドのガードが誤検知するためである。

- 専用のファイル作成・編集ツール（`Write`・`Edit` や同等のツール）を使う。Bash の heredoc、リダイレクト、`sed -i`、`python3` などのスクリプトでは編集せず、編集用の一時スクリプトも作らない。
- 実行環境の既定の案内がシェルでの編集を認めていても、この規則に従う。
- 専用ツールがない環境では、その環境の編集手段を使う。
- 例外は、フォーマッタや生成コマンドによる更新、`git mv`・`git rm` などのファイル操作、承認済みプランに書いた多数ファイルへの機械的な一括置換だけである。
- 専用ツールがガードや権限で止められても、シェルで迂回しない。

## コミットの規則（正本）

どの実行モードでも、Phase 1 から Phase 3 まで従う。PR は squash merge されるため、途中のコミットの数や粒度は問わない。

- 作業ブランチでは、区切りのよい時点で、自分の判断で `git commit` してよい。戻せる地点を残すためである。`main` へのコミットは hook が拒否する。
- 変更したファイルを個別に `git add` する。`git add -A` と `git add .` は使わない。
- メッセージは `<type>(#<issue番号>): <英語の短い説明>` とする。type は `feat` / `fix` / `refactor` / `chore` / `style` / `test` / `docs` から選ぶ。
- メッセージに `Co-Authored-By:` や、メールアドレスを含む trailer を書かない。すべての agent に適用し、実行環境の既定の案内が付けるよう求めていても、この規則に従う。レビューの観点 6 で blocking になり、push 後は履歴を書き換えないと解消できないためである。
- git hook が失敗したら、内容を確認して直す。`--no-verify` は、ユーザーが認めた場合だけ使う。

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

- ユーザーが issue 番号を伝えた場合（`/work #N` 形式・delegated worker mode を含む）:
    - `commands/new-issue.md` は Read しない
    - `/work` Phase 0 または delegated payload で既に取得済みの issue 内容（`title,body,parent` 等）をそのまま再利用し、`gh issue view` を再実行しない（未取得の場合のみ `gh issue view <番号> --json title,body` を実行する）
    - 以降その issue を作業の起点とする

- issue 番号が伝えられていない場合:
    - issue は Step 2 のプラン案へのユーザー承認（確定）後に自動作成する
    - ここでは何もせず Step 1 へ進む

以降、全てのコミットメッセージに `#<issue番号>` を含める。

#### Step 1: 現状調査の引き継ぎと補完

- `principles/INDEX.md` を Read し、その規則に従って Playbook を1つと該当する原則を選び、全文 Read する。以降の調査・計画・実装・検証は、選んだ Playbook の該当する節に沿って進める
    - `INDEX.md` がない場合は、対象リポジトリで `install.sh` の再実行が必要なことを内部プランと最終報告に書き、Playbook と原則なしで続ける
    - Playbook と原則は、Phase 1 では Step 1〜3 の進め方だけを補う（Phase 3 の修正での原則の使い方は「修正時の原則」に従う）。承認ゲート、`approved-scope.txt`、ブランチ作成、Step 3.0、コミットの規則、Phase 2 以降はこのファイルが所有する
- work.md の現状調査結果を引き継ぐ
- `docs/.ai/repo.profile.json` および `docs/L3_implementation/specification_summary.md` は、`/work` または自分の調査（container worker mode）で読んだ範囲を再利用する（「ファイルの読み方」）
- Step 2（プラン案策定）に必要な情報が不足している場合のみ、差分を調査・補完する
- issue の `Current Behavior` は、根拠（`path:symbol`）を現在のコードで確認できれば再利用し、不足分だけ調べる
- 未確認事項が残る場合はユーザーに報告し、確定するまで Step 2 に進まない
- delegated worker mode では project-wide handoff を引き継ぎ、issue-specific な不足だけを補完する。再読理由と supplemental evidence を plan に記録する
- 対象 repository が詳細 docs の配置やディレクトリ内 README の扱いを定めている場合は、その方針と正本を変更対象の調査・プランに含める。
- README.md・索引・一覧などの docs 更新は Phase 2 Step 2 の `/docs-sync` の責務であり、plan の変更対象に含めない。`docs/*` の投影更新はすべて `/docs-sync` が担うため、Phase 1 の変更対象には実装ファイルとテストファイルのみを含める。

※ 事実が確定できない場合、ユーザーに理由を報告し、提案を提示して判断を仰ぐ

#### Step 2: プラン案策定（必須・スキップ不可）
AI が提示するのはプラン「案」であり、確定ではない。ユーザーの承認（または修正指示を反映した再提示への承認）で初めて確定する。プランは、実装・範囲確認・レビューに使う「内部プラン」と、ユーザーに見せる「要約」に分ける。

##### 内部プラン

以下をすべて含めて作成する。ユーザーへの表示を短くすることを理由に、項目や深さを減らさない。

`trivial.md` を選んだ場合だけ、各項目を1行で書いてよく、該当しない項目（リスク、ロールバック方針など）は `N/A` でよい。項目自体は省かず、完了条件・変更対象・検証方法・利用ツール・ファイル一覧・タスクリストは `N/A` にしない。短くしてよいのは記載だけで、ユーザーへの提示と承認、`approved-scope.txt`、`/docs-sync`、`/review-merge` は変わらない。ユーザーがより詳しい Playbook を求めたら、選び直してプランを作り直し、再提示する。

- 完了条件
- ユーザー決定事項（ユーザーが対話の中で明示的に選んだ方法・方針・範囲。選択肢と選択結果をそのまま記録する。なければ `none`）
- 選んだ Playbook と、適用した原則ごとに変えた判断（判断を変えなかった原則は書かない）
- 変更前 / 変更後の状態（Before / After）
- 変更対象（最小単位。Phase 1 で更新する実装・テストのみ。README.md・docs/* は一切含めない）
- 想定される影響とリスク
- 検証方法（成功条件と、実装中に実行する関連テスト。「テスト実行の規則」に従って選ぶ）
- ロールバック方針
- 利用ツール（Phase 1 の承認範囲）:
    - `tool:git_write`（git add / commit / switch / branch 等） — 必須
    - `tool:gh_label_write` — 必須（新規ラベル作成の承認範囲。作成しない場合も列挙する）
    - `tool:gh_issue_write` / `tool:gh_pr_write` / 親 chain / ログ追記先は plan にも session-approved にも含めない。session-approved は Phase 1 Step 3 のガードだけで、Phase 2 以降はその責務外である
- 新規作成ファイル（絶対パス）— プラン本文で言及した実装ファイル・テストファイルを漏れなく転記する
- 編集ファイル（絶対パス）— 同上
- タスクリスト（以下を必ず含む）
    - 作業ブランチの作成（feat/change/fix/test/chore-<slug>）
    - 実行手順（順序付き）
    - テストケースの作成/更新
    - 関連テストの実行

Phase 2 以降の固定動作（親 chain の close、GitHub・push の確認、`/docs-sync`、PR 作成、ログ追記）は plan の承認対象ではなく、各 Phase の定義に従う。

親がユーザーに承認を提示する応答には、`commands/work.md` の「Slack 通知に渡す状態」に従って承認待ちを記載する。delegated worker の plan と Ready PR は親へ引き渡し、worker の完了通知は記載しない。

##### ユーザーへの提示（`/task`・`/task-manager` 共通の正本）

承認を求めるときは、ホスト・コンテナのどちらでも次だけを見せる。

- 変更前と変更後: ユーザーにとって何が変わるかを、平易な言葉で短く書く
- 使用する Playbook: 選んだ Playbook 名（`INDEX.md` が未導入ならその旨）
- 適用した原則と変えた判断: 内部プランに記録した原則ごとに、変えた判断を1行で書く。名前だけを並べない（該当なし・`INDEX.md` 未導入ならその旨）
- タスクリスト: 内部プランのタスクリスト
- 承認の質問を1つ: 承認後は merge まで続けて進めることを明記する（中断を勧める場合は、次の「上流の見直しを勧める場合」の質問に置き換える）

次に該当する場合だけ、それぞれ1〜2行を加える。該当する場合は省略してはならない。

- ユーザーにしか決められない判断（推奨案を添える）
- 承認後にユーザーが行う必要がある作業
- 取り消せない影響、または注意が必要な副作用

ファイル一覧・検証方法・利用ツール・ログ追記の説明は、ユーザーが求めない限り見せない。内部プランは保持し、求められたら全文を表示する。詳細を表示しただけでは承認とみなさない。

要約への承認は内部プラン全体への承認とする。承認後に方法・範囲・完了条件を変える場合は、Step 3.0 に従って再承認を得る。

##### 上流の見直しを勧める場合（中断の推奨）

上流のデータ形式・契約・設計の制約により、issue の範囲内の実装では目的を適切に達成できず、回避策にしかならないことを、具体的な証拠で示せる場合に使う。理想形との差があるだけなら、通常の提示を使う。

「ユーザーへの提示」の項目に、次の3点を加える。

1. 上流の理想形: 何をどう変えるか
2. 範囲内の案と、それを推奨しない理由: 根拠とした証拠を添える
3. 中断して上流を先に直す推奨

質問は、通常の承認の質問の代わりに、「中断して上流を先に直すか、範囲内の案で進めるか」の1つにする。範囲内の案を選べば merge まで続けて進めることを明記する。内部プランは、範囲内の案について全項目を完成させておく。worker は通常のプランと同じく `state: awaiting_plan_approval` で返す（`needs_decision` は Step 3.0 の停止に使う）。

- 範囲内の案を選んだ場合は、内部プラン全体と merge までの承認とみなし、選択をユーザー決定事項に記録して進める。同じ論点を蒸し返さない。
- 中断を選んだ場合は、ブランチ・issue・`approved-scope.txt` を作らず、リポジトリも GitHub も変更しないまま終了して `/work` へ戻る。上流の修正は別 issue として提案し、自動では作成しない。設計どおりの停止なので、停止ログには記録しない。

※ Step 3 の実行前に、この形式で明確な許可を得ること（必須）。delegated worker mode は内部プランと要約を `/task-manager` に返し、同 workflow が issue-specific approval を relay する

ユーザーから OK が出た場合、以下の順序で進める（対象 issue 番号 N は commit・PR で使う。session-approved には含めない）:
    - **issue が未作成の場合**（Step 0 で issue 番号がなかった場合）:
        - `commands/new-issue.md` を Read し、**Step 4〜Step 5 のみ**実行して issue を作成する（Step 1〜3・Step 6・ユーザー確認はスキップ）。現在の GitHub repository（`gh repo view` で観測し `--repo` で固定）と新規ラベル作成の承認範囲を渡し、確定済みプランの内容を `${TEMPLATES_DIR}/issue.md` の各セクションに英語で埋める（`/work` G-2 の確認結果・根拠は除く）。作成した issue 番号を以降の起点（N）とする（`gh issue create` は session-approved の対象外）。計画中に `issue_pr: none` で保存した記録があれば、共有契約 5 の `link` で番号を補完する
    - **issue が作成済みの場合**: Step 0 で確定した issue 番号を N とする
    - セッション temp ディレクトリを 1 回だけ解決する（`hooks/lib/session-paths.sh` が `session_id_resolve` を再利用して repository 別の絶対パスを 1 行で返す。brace expansion や代入への command substitution を避けるため単一コマンドで実行、issue #316/#515）:
        - Claude Code: `bash .claude/hooks/lib/session-paths.sh session-tmp-dir`
        - Codex CLI: `bash .codex/hooks/lib/session-paths.sh session-tmp-dir`
        - どちらでもない親（`agy` など）: Codex CLI と同じパスを使い、`commands/work.md` の「親のセッション ID（共有契約）」に従って ID を付ける
      出力された 1 行の絶対パスを以降 `SESSION_TMP_DIR` として保持し、Phase 2・`/docs-sync`・`/git-pr`・`/review-merge` で再利用する（解決に失敗した場合は session-approved / session tmp を使う処理をスキップしてブランチ作成へ進む）。resolve-then-embed で `mkdir -p "<取得した絶対パス>"` を実行する。
    - 承認範囲ブロックを書く: Write ツールで `${SESSION_TMP_DIR}/approved-scope.txt` に、plan でユーザーが承認した Phase 1 の entry だけを 1 行 1 エントリで書く。許可される entry は `file:<絶対パス>`（Phase 1 で新規作成・編集する実装・テストファイル）と、必須の `tool:git_write` / `tool:gh_label_write` のみ。相対パス・glob・リポジトリ外のパス・番号付き `tool:gh_*`・ログ追記先は書かない。**`session-approved` への手動二重書き込みは行わない**（検証スクリプトが未作成の `session-approved` を検証済み `approved-scope.txt` から原子的に生成する）。
    - 検証する: `bash .claude/scripts/verify-session-approved.sh`（Codex CLI は `.codex/scripts/...`。issue 番号は不要）を実行する。結果は 1 行で返る:
        - `OK`（exit 0）: 検証済み `approved-scope.txt` から `session-approved` を生成・検証し（`tool:git_write` がなければ追記）、検証マーカー（`session-approved.verified`）と配送先スナップショット（`session-paths.sh delivery-snapshot`、read-only・キー名要約を stderr 出力）を固定する。ユーザーへは Step 3 の開始前に、この要約（キー名と有無のみ。URL・設定元パスは含めない）をチャットで報告する
        - 同じ session に検証済みの `session-approved` が既にある場合（同じ session で先に別の作業を承認した場合など）は、このプラン承認に基づき、代わりに `verify-session-approved.sh amend` を実行する
        - `NG: ...`（exit 1）: 理由に従って修正し再実行する（最大 3 回、各回の結果を短く報告）
        - `STOP: ...`（exit 3）: 3 回連続 NG、承認範囲ブロック自体が不正、またはリポジトリ外のパスが必要な場合。作業を止めて報告し、plan の変更は Step 2 から再承認を得る
        - exit 2（環境・入力不備）: スキップせず報告する
    - 注: マーカーは検証スクリプトだけが書き、検証後の `session-approved` は write-once（Phase 1 の実装範囲のみ）。Phase 2 開始時に `verify-session-approved.sh release` でマーカーを外す（配送先スナップショットは残る）。Phase 1 中の範囲変更は Step 3.0 に従い再承認後に `amend` を使う。
    - 通常モードでは approved plan の作業ブランチを作成または切り替える。delegated worker mode でも、plan 承認後に payload の `Base SHA`（共有 working tree の現在 HEAD、latest `origin/main`）から作業ブランチ `feat/<issue-number>-<slug>` を作成する（別 worktree は作らない）
    - 作業ブランチ切替後、Claude Code だけが Git の返した branch name を使い、`/rename <作業ブランチ名>` と同じ結果になるよう更新する。Codex CLI はスキップし、失敗しても実装を止めない:
      ```bash
      branch_name=$(git branch --show-current)
      bash .claude/scripts/rename-thread.sh "$branch_name" || true
      ```
    - 作業ブランチの作成直後に、どの実行モードでも `pending-log.sh absorb "#<N>"` を実行し（親から記録の ID を渡されていれば、先に `pending-log.sh link "#<N>" <ID>...` で引き継ぐ）、変更があればログだけを commit する（`commands/work.md` の「ミス・停止ログへの自動追記（共有契約）」5・6）
    - Step 3 へ進む

ユーザーから質問や変更があった場合:
    - ユーザーの質問・変更に対応する

#### Step 3: 実行（実装のみ）
この Step の責務は実装のみ（コード・テスト・コード内 Why コメント）である。`docs/*` および `README.md` は一切更新しない（すべての docs 投影更新は Phase 2 Step 2 の `/docs-sync` の責務）。

3.0 逸脱時の停止規則（Phase 1 の実装中のみ有効。Phase 2 以降には適用しない）:
    - 承認済みプランの**方法・スコープ・完了条件**のいずれかに従えない、または従わない方が良いと判断した場合は、実装を止めてユーザーに報告し、ユーザーの再承認を得てから続ける。session-approved は Write で書き換えない（write-once）。再承認は、内部プランを更新したうえで、何をなぜ変えるかを Step 2 の提示形式で示して求める。再承認後は、新しい作業範囲を確定し、新しい承認範囲ブロックを Write ツールで書いたうえで `bash .claude/scripts/verify-session-approved.sh amend`（Codex CLI は `.codex/scripts/...`）を実行する。`amend` は承認範囲ブロックから session-approved を作り直して再検証し、配送先スナップショットを取り直す。`amend` はユーザーの再承認後にだけ実行し、hook の自動承認対象ではない（通常の権限確認に従う）。実装範囲に追加が必要なファイルはユーザーへの報告に含める。この規則は Phase 1 の実装範囲にだけ適用し、`/docs-sync` が見つける docs 更新は対象外である。事後報告で済ませない。
    - ユーザー決定事項（Step 2）に反する方法への変更も同様に停止対象とする。
    - 作業の規模・検証の難しさ・リスクの高さは、方法を黙って変更・代替する理由にならない。困難ならそのまま報告して判断を仰ぐ。
    - 完了条件の一部が満たせない場合も、満たしたことにせず未達として報告する。
    - ログ追記: 実装中にミスが発生した場合、または停止した場合は、`commands/work.md` の「ミス・停止ログへの自動追記（共有契約）」に従って、その時点で保存し、作業ブランチのログへ取り込む。Phase 2 以降の異常は本規則ではなく「Phase 2 以降・リポジトリ外操作の異常時」節に従う。

3.1 作業プランと、選んだ Playbook の「実装」に従って実装を行う。作業中に別の原則の発動条件に当てはまったら、その原則を全文 Read して適用する。原則に従うために承認済みの方法・範囲・完了条件を変える場合は 3.0 に従う。非自明な設計判断・不変条件（invariant）・制約および関連 issue 参照は、ファイル単位の L3 doc を作成せず、`commands/coding-general.md` の原則に従って該当コードの近傍に簡潔な Why コメントとして残す

3.2 実装完了後:
    - 選んだ Playbook の「検証」を行う。ローカルで実行する範囲は「テスト実行の規則」に従う。
    - 承認済みプランの関連テストを実行する。完了条件を1項目ずつ「達成 / 未達 / 代替」に分類し、各項目の根拠（実行したコマンドと結果、対応する diff 箇所など）を記録する。CI の結果を根拠とする項目は、CI の成功後に確定する。未達・代替があれば Step 3.0 に従い停止して再承認を得る。生成物を出力するスクリプトを変更した場合は、生成物が最新かも確認する。実行できないことが分かっている検証コマンドは、理由を記録して「未達」または「代替」として扱う。
    - 実装レビューの確認を待たずに以下を実行する（`docs/*` および `README.md` は一切更新しない）。追加修正が必要になった場合は同じ PR にコミットを追加する。
        - 未コミットの変更が残っていれば、「コミットの規則」に従ってコミットする。すべてコミット済みなら何もしない
        - ユーザー確認なしに即座に Phase 2 へ進む（GitHub Issue への自動コメントは投稿せず、PR 本文とコミット履歴に集約する）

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

#### Step 1. PR 本文・タイトル・`/docs-sync` 引き継ぎの準備

Phase 1 Step 2 で解決済みの `SESSION_TMP_DIR` をそのまま再利用する（非 main ブランチ再開などで未解決の場合のみ、`bash .claude/hooks/lib/session-paths.sh session-tmp-dir` / Codex: `.codex/...` で解決し、resolve-then-embed で `mkdir -p "<取得した絶対パス>"` を実行する）。

- 最初に `pending-log.sh absorb "#<N>"` を実行し、変更があればログだけを commit する。出力に `other-work` があれば、共有契約 9 に従い、別作業の pending ログの自動合流であることと各記録の `issue_pr` を、PR 本文の `Changed Files` の `logs/...` の行と `Notes for Reviewers` の両方に書く
- `${TEMPLATES_DIR}/pr.md` をもとに公開用 PR 本文を作成する（内部用 `/docs-sync` 引き継ぎセクションは含めない）。冒頭の `Deviations from the approved plan` には、承認済みプランからの逸脱・未達・代替を事実のみで書く（再承認を得たものも、その旨とともに記載する）。なければ `none`
- `Playbook and principles` には、使った Playbook と、判断を変えた原則だけを、テンプレートの固定形式のまま書く（`principles/INDEX.md` のルール4）。内部プランから写し、実装中に加えた原則も含める。集計スクリプトが読むため、見出しや行の形を変えない
- `Plan Second Opinion` には、親から渡された記録をそのまま写す。自分で補ったり、評価を書き換えたりしない。渡されていない場合は `Not run: <理由>` の1行だけにする（通常モードと delegated worker mode では `Not run: host runtime`）
- **PR のタイトル・本文は英語で記述する**
- PR タイトルの Conventional Commit type は PR 全体の主目的に基づき `feat` / `fix` / `refactor` / `chore` / `style` / `test` / `docs` から選び、primary implementation commit と同じ type にする
- PR タイトルの description は PR 全体の目的を英語で簡潔に表し、primary implementation commit の目的と整合させる
- PR に含まれる commit が 1 件か複数かにかかわらず、同じ PR タイトル形式を使用する
- 以下の 3 ファイルを `SESSION_TMP_DIR` に書き出し、`SESSION_TMP_DIR` を後続の `/docs-sync`・`/git-pr` へ引き継ぐ:
    - `${SESSION_TMP_DIR}/pr-title.txt`: PR タイトル（形式: `<type>(#<issue番号>): <英語 description>`）
    - `${SESSION_TMP_DIR}/pr-body.md`: 公開用 PR 本文（テンプレートを実際の値で埋めたもの）
    - `${SESSION_TMP_DIR}/docs-sync-handoff.md`: `/docs-sync` 専用の内部引き継ぎノート（公開 PR 本文には含めない）。英語の固定構造で記述し、`Specific docs sections to update` には Phase 1 の調査で確認済みの `docs/L3_implementation/specification_summary.md:<line-range>` 形式の citation を書く（再度 Read して探し直さない。未特定の場合のみファイル名・説明文または `"none"`）:
      ```markdown
      ## Handoff Notes for /docs-sync
      - Design intent / background: <why this change was made; "none" if obvious>
      - Side effects not visible in git diff: <env vars, external services, manual steps, infra; "none" if N/A>
      - Potential misreads by docs-sync: <anything that could be misinterpreted; "none" if N/A>
      - Specific docs sections to update: <file:line-range citations, file/section names, or "none">
      ```

#### Step 2. ドキュメントの更新（`/docs-sync` の実行）

Step 1 の完了後、追加変更の有無などをユーザーに確認せず、`/docs-sync` を必ず自動実行する（スキップしない）。

`/docs-sync` が停止または失敗として返った場合は処理を止め、ユーザーへ報告する（`/git-pr` は実行しない）。HARD STOP 時の `/init-docs` documentation-only mode によるドキュメント同期は `/docs-sync` が所有し、AI 判断で省略・代替せず必ず実行される（plan の承認対象ではなく固定動作）。部分完了・失敗時は「Phase 2 以降・リポジトリ外操作の異常時」節に従う。

#### Step 3. PR の作成（`/git-pr` の実行）

承認の範囲内なら、ユーザー確認なしに即座に `/git-pr` を実行する（push → PR 作成まで完結）。`/git-pr` は Step 5 の push 直前に `check-delivery-snapshot.sh` を実行して連続する push・PR 作成を検証し、`OK` 以外なら書き込み前に停止して報告する（再承認は求めない）。スナップショットは session dir の非公開ファイルで、issue・PR・コミット・ログには転記しない。
PR の作成直後に、`/git-pr` を実行した担当が `pending-log.sh link "#<N> / PR #<P>"` を実行する。PR 作成前の記録を発生元の PR に紐付けるためで、すでに push したログのためだけに commit・push はしない（共有契約 5・7）。`unlinked` の扱いも共有契約 5 に従う。
Phase 3 へ進む。

delegated worker mode では Ready PR 作成後、issue number、approved plan、branch、base/head SHA、PR number/URL、changed source/test/docs、observable changes、design decisions、tests、risks/followups（Phase 2 で `task-phase2: auto stash` を作成した場合は stash 名と復元方法 `git stash pop` も含む）を implementation handoff として `/task-manager` へ返し、merge せず待機する。

---

### Phase 3: 親エージェントによる Ready PR レビュー・merge

Ready PR 作成の通知を受けた**親エージェント**が、`commands/review-merge.md` の呼び出しと、必要時の修正・再試行ループ（最大3回）を行う。単発の PR レビュー・判定検証・CI/merge 前検証・squash merge・ローカル `main` 同期・`close-issue` 呼び出しの正本は `commands/review-merge.md` であり、このファイルには複製しない。

`/work` に由来する実行では、以下の `<PR>` に、承認済み repository と base・head を照合した完全な PR URL を使う。

- 通常モード: `/task` を実行しているトップレベル agent
  - サブエージェントを起動できない場合、またはそれ自身がサブエージェントとして起動された場合は、Phase 3 を実行せず Ready PR の handoff（PR URL、head SHA、issue、検証結果）を返して終了する。レビューと merge は、サブエージェントを起動できる親が `/review-merge` で行う。
- delegated worker mode: `/task-manager`（worker は Ready PR handoff を返して待機するだけで、この Phase を実行しない）
- 修正を push する前の検証は「テスト実行の規則」に従う。
- 修正は既存 PR ブランチへの commit/push のみで行い、push の直前に `check-delivery-snapshot.sh` を実行して `OK` 以外なら push せず停止して報告する。PR の作り直しや `/git-pr` の再実行はしない（PR 番号・レビュー履歴・issue リンクを保つため）。通常モードでは親自身が修正する。delegated mode では `/task-manager` が同じ worker を指摘つきで再開して修正させる。

#### 修正時の原則

`changes_requested` の `fix` と修正可能な `ci_failed` の両方に適用する。通常モードの親にも、再開された worker にも適用する。

- 修正前に `principles/INDEX.md` の発動条件から、指摘・失敗と修正内容に当てはまる原則（特に「不具合と検証」）を選び直す。Phase 1 の選択をそのまま流用しない。`INDEX.md` と選んだ原則は、内容が会話に残っていれば再読せず、残っていなければ全文 Read する。
- 原因を特定してから直す。検査を緩める、例外を握りつぶすなど、指摘や失敗の表示だけを消す回避策で済ませない。
- 原則に従うために承認済みの方法・範囲・完了条件を変える必要がある場合は、修正も push もせず `hold` として停止し、人間へエスカレーションする。`ci_failed` でも同じである。worker は変更せず、理由を親へ返す。
- `INDEX.md` がない場合は、原則なしで続け、未導入を最終報告に書く。

#### 修正時のログ

`changes_requested` の `fix` と修正可能な `ci_failed` の両方で、修正を push する前に必ず行う。

1. その回で発覚したミスや停止を、`issue_pr: #<N> / PR #<P>` で `pending-log.sh add <mistakes|stops> post-pr <ファイル>` により保存する。
2. `pending-log.sh absorb "#<N> / PR #<P>"` を実行し、ログの変更を commit して、修正と同じ push に含める。

修正コミットのない回（`rebut` のみ、`approve`）と停止（`hold`、3回の上限到達、修正不能な障害）では、1 だけを行い、ログのために push しない（共有契約 7）。`/review-merge` が返した `log_events` も、受け取った親が同じ規則で保存する。

#### ループ（最大3回）

最大3回の上限には `rebuttals` による再評価ラウンドも含む。merge は承認済み完了条件を満たし、CI が成功し、未解消の blocking 指摘が残っていない場合のみ行う。

1. `commands/review-merge.md` を完全に Read し、次の呼び出し契約で単発のレビュー・merge を実行する（1〜3回目）:
   - `caller_mode`: `task`
   - `pr`: 承認済み repository と base・head を照合した完全な PR URL
   - `issue`: `#<Step 0 で確定した issue 番号>`
   - `approved_plan`: 承認済みプランのうち、完了条件・範囲・承認済みの方法・ユーザー決定事項だけ。選んだ Playbook・原則とその理由は渡さない（レビュアーが独立に選ぶため）
   - `rebuttals`: 初回は `none`。再評価時のみ前回の `rebut` 対象と一次証拠の一覧
   - 任意（取得済みなら渡す）: `session_tmp_dir`（解決済み `SESSION_TMP_DIR`）、`parent_issue`（`/work` Phase 0 で取得済みの親 issue 番号または `none`）
   - `worker_runtime`: `/work` が決めた値（`--no-container` なら `host`）。再評価を含む全ラウンドで同じ値を渡す
2. `status: merged` → 最終報告へ進む。`review_result`・`merge_result`・`close_issue_result`・`log_events` を最終報告（F・G・I）に転記する。
3. `status: changes_requested`（1〜2回目）:
   - 形式不正（`review_result.malformed_or_retry_note`）による `changes_requested` はコード修正・disposition 分類を行わず次回の呼び出しへ進む（1回として数える）。
   - それ以外の blocking 指摘は、1件ごとに一次証拠に基づいて次の3種の disposition に分類する:
     - `fix`: 承認済み契約・プラン・既存挙動に照らして確認された不具合。「修正時の原則」に従って修正し（レビュアーの修正案をそのまま採用する必要はなく、仕様・既存挙動に沿う適切な修正でよい）、コミットする。
     - `rebut`: 一次証拠（issue の目的・完了条件・承認済み仕様・呼び出し経路・テスト）で反証可能な指摘。事実の誤りだけでなく、コード上は成立しても、対象機能の用途・脅威モデルの外か通常運用で起きない極低確率のケースで、実害も限定的なものを含む。基準は `commands/review-merge.md` の「blocking の適格基準」とし、到達経路・発生条件・実害を欠く指摘も、自動的に `fix` とせずこの基準に照らす。一次証拠を添えて `rebuttals` に載せ、`commands/review-merge.md` で**1つの blocking 指摘につき最大1回**の再評価を依頼する（最大3回の上限に含む）。観点 6（セキュリティ・プライバシー）は常に blocking かつ反証不可（`rebut` 不可）。既に1回 `rebut` して再評価を受けた指摘がなお blocking のまま（未解消の対立）であれば、merge せず停止して人間へエスカレーションする。
     - `hold`: 証拠不足、または承認済み設計・プランの変更が必要な指摘。merge せず停止して人間へエスカレーションする。
   - PR コメントへの1行 disposition ログ記録: 各 blocking 指摘の disposition と理由を1行ずつ（例: `- [fix|rebut|hold] <file>:<line> <理由・一次証拠>`）まとめ、merge 前（次回の `commands/review-merge.md` 呼び出し前）または停止時（`hold`・再評価後の未解消対立）に PR コメント（`gh pr comment <PR>`）として記録する。書き込み直前に `check-delivery-snapshot.sh` を実行し、`OK` 以外なら停止して報告する。個人情報・秘密情報の値そのものはコメントに含めない。これは実装側の対応ログであり、`commands/review-merge.md` が投稿するレビュー結果コメントとは別に残す。結果コメントの目印（`<!-- review-merge:result:v1 -->`）は付けない。前回のレビュー結果は `commands/review-merge.md` が PR から取得するため、呼び出し時に渡さない。
   - 同一ラウンドの遷移:
     - 1件でも `hold` または再評価後も未解消の `rebut` がある場合は、上記 PR コメントを記録したうえで **merge せず**停止し、人間へエスカレーションする。
     - `fix` がある場合は修正・コミットの後、push の直前に `check-delivery-snapshot.sh` を実行し、`OK` 以外なら push せず停止して報告する。同じ PR ブランチへ push し（`/work` に由来する実行では、承認済みの remote・完全な送信先 ref・タグとサブモジュールの扱いを `/git-pr` Step 5 と同様に明示する）、`rebut` が混在する場合はそれも `rebuttals` に渡して次回の `commands/review-merge.md` 呼び出しへ戻る。
     - 初回 `rebut` のみの場合はコード修正・push を行わず、`rebuttals` を渡して次回の `commands/review-merge.md` 呼び出しへ戻る。
4. `status: ci_failed`（1〜2回目）:
   - `stop_reason` の失敗 check がコード・テスト・設定の修正で解消可能（fixable）であれば、「修正時の原則」に従った修正・コミット・`check-delivery-snapshot.sh` 検証・同じ PR ブランチへの push を行い、次回の `commands/review-merge.md` 呼び出しへ戻る。
   - 「修正時の原則」により `hold` となる場合、または修正不能な外部障害等の場合は **merge せず**停止して報告する。
5. `status: stopped` または 3回目でも `merged` にならなければ、**merge せず**終了する:
   - 3回目に `changes_requested` で終了した場合も、最終回の blocking 指摘の disposition（未解消・`hold` 等）と理由を1行ずつ PR コメント（`gh pr comment <PR>`、直前に `check-delivery-snapshot.sh` 検証）に記録する。
   - 1〜2回目で merge 前の head ずれにより `stopped` が返った場合のみ、回数を1回消費して次回の `commands/review-merge.md` 呼び出しへ戻ってよい。3回目で merge 前に head がずれていた場合は、追加レビューを行わず merge せずに停止して報告する。
   - 通らなかった理由（最終回の blocking 指摘・`stop_reason` と各回の要約）、PR URL、ブランチ、ユーザーが取れる次の手を最終報告に明示する。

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

I. ログ追記: `logs/log_ai_mistakes.md` / `logs/log_workflow_stops.md` への記録を、共有契約 8 の形で事象ごとに書く（本 PR に同梱、またはローカル pending に保存済み・次回 PR で自動合流）。合流した別作業の記録と `held` の記録、保存に失敗した事象とその理由も書く。なければ `none`

delegated worker mode の worker は A〜E（該当時は H を含む）を含む handoff を返して終了する。F・G は親エージェント（`/task-manager`）が報告する。
