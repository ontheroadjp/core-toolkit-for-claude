# /work

実装履歴用に入口（work / work-multi）と対象ごとの元依頼・受理時の issue・実装前補足の境界を親で区別して task-manager に引き継ぐ。会話全文を転記しない。原文のローカル保存は既定で無効。利用者が対象を明示して許可済みの場合だけ保存可。保存確認を通常のゲートに加えない。

単一 issue と複数 issue の両方に対する唯一の実装エントリポイントです。入力全体の read-only preflight、workspace 管理、routing、委譲後の cleanup を所有します。

```text
/work #123
/work #123 #456
/work #123 #456 #789
/work --agent codex #123
/work --agent agy #123
/work
```

## ミス・停止ログへの自動追記（共有契約）

`/work` 配下で動く全 command（`/task`・`/task-manager`・`/review-merge`）は、次の契約に従って AI 自身がログへ追記する。各 command は自分がこの節を参照していることと、自分に固有の発生ポイントだけを持ち、以下を再記述しない。

1. **対象ファイル。** 実行中の repository の `logs/log_ai_mistakes.md`（AI のミス）と `logs/log_workflow_stops.md`（完了せず停止した場所と理由）。各 repository が自分のログを持つ。人間は読むだけで書かない。AI が `/work` の実行中に自動で追記する。
2. **承認。** ログ追記は `/work` の常設規則であり、プラン項目として毎回提示しない。追記のたびの確認もしない。session-approved は Phase 1 Step 3 のガードだけを表すため、ログ追記先の 2 ファイルは含めない（作業リポジトリ内の編集は通常の権限判定で通る）。
3. **トリガー。** ミス: AI のミスで、自己検知・ユーザー指摘・レビュアー指摘・CI や hook の指摘で発覚したもの。停止: 想定外の停止、失敗による停止、不要だった確認・承認要求。設計どおりの承認待ち、正常な完了、ユーザーの方針変更は記録しない。
   - 仕様等の読み取り方法については、出力が切れて再取得が必要になった場合だけミスとして記録する。シェルで正常に読めたことはミスにも再発にも数えない。
4. **書き方。** 各ログ冒頭の運用ルール・固定キー・語彙に従う。事実のみ書き、憶測は書かない。個人情報・秘密情報・ユーザー固有の絶対パスを書かない。同じ事象を重複して記録しない。ミスが停止の原因なら両方に記録し、互いの見出しを参照する。
   - ミスの保存前に、保存担当（代理保存する親を含む）が `logs/log_ai_mistakes.md` と、`git rev-parse --git-common-dir` が示す共有 Git ディレクトリの `claude-code-kit/pending-logs/` 内の `new/`・`claimed/` 以下の `mistakes-*.md` を検索する。コマンド名やエラーなどの特徴語で絞り、候補の見出しと必要な項目だけを読む。
   - 同じ ID は1件と数える。カテゴリだけで決めず、操作と失敗内容を照合する。同一事象の重複を除き、別の機会に同じ失敗が起きたら再発とする。
   - 再発時は `improvement` に過去の記録の ID と見出し、対策は issue で決めることを書く。`preventable_by` は既存の語彙を使う。
5. **保存と取り込み。** どの場面の事象も、気付いた時点で pending に保存し、作業ブランチがログへ取り込む。ログファイルへ直接は書かない。操作は `.toolkit/scripts/pending-log.sh`で行う。pending は共有 Git ディレクトリにあり、worktree を消しても残る。スクリプトが消すのは、記録が `origin/main` に入った後だけである。
   - **保存**: 雛形のキーを順に1行ずつ書いたエントリ（見出しは番号なしの `### <一行要約>`）をセッション一時ディレクトリに Write し、`pending-log.sh add <mistakes|stops> <pre-pr|post-pr> <ファイル>` を実行する。PR 作成後の事象は `post-pr` とする。
   - **`issue_pr:`**: 発生元の作業を書く。PR 作成後は `#<N> / PR #<P>`（issue がなければ `PR #<P>`）、PR 作成前は `#<N>`、issue もまだない場合だけ `none` とする。
   - **番号の補完**: `none` で保存した場合は、issue の作成直後に `pending-log.sh link "#<N>" <保存時に出力された ID>...` を実行する。PR の作成直後には、必ず `pending-log.sh link "#<N> / PR #<P>"` を実行する。1つの issue に複数の PR があっても、発生元の PR を特定できるようにするためである。ID なしの `link` は、この作業が保存した記録だけを、他のブランチが取り込んだ後でも補完する。ID の指定は「この作業が保存した記録である」という宣言なので、指定してよいのは、この作業の親か worker が `add` で受け取った ID だけである。`unlinked` と出力された記録も同じ基準で扱い、`absorb` の分類や issue 番号の一致を根拠に補完しない。確認できなければ補完せず報告する。
   - **取り込み**: 作業ブランチの作成直後、PR 本文の準備時、Phase 3 の修正コミットの前に、`pending-log.sh absorb "<現在の作業の issue_pr>"` を実行する。PR 番号のない記録は、issue 番号が同じでも、この作業が保存したと確認できなければ `other-work` になる。作業ブランチの作成前に別のセッション（コンテナ worker の親など）が保存した自作業の記録は、受け取った ID で先に `pending-log.sh link "#<N>" <ID>...` を実行し、この作業ブランチに引き継ぐ。
   - **担当**: 気付いた担当が保存する。書き込めない担当（承認前のコンテナ worker、レビュアー）は、事象の事実を回答で返し、受け取った親が1回だけ保存する。
6. **commit と head の固定。** 取り込んだログは、他の変更と分けて commit する。merge 前に head を変えてはいけないのは、`approve` 済みでこれから merge する reviewed head だけである。`changes_requested` の `fix` と修正可能な `ci_failed` では、再レビューのためにいずれにせよ push するので、その回の事象のログを修正の push に必ず含める。
7. **push しない場面。** 修正コミットのない場面では、保存で記録を完了とし、次回の PR に取り込みを任せる。ログのためだけの commit・push・PR・`/work` は行わず、CI を余分に待たない。Phase 0 の停止、plan 承認前、`rebut` のみの回、`approve` の回、`hold`、3回の上限到達、修正不能な障害、merge・close の異常、`standalone` のレビューが当たる。
8. **best-effort と報告。** 記録の失敗は gate・routing・approval・validation・merge・completion・停止判断を一切変更せず、追加の確認も求めない。
   - 検索に失敗しても、未作成や権限不足で一部を読めなくても、読める範囲で照合し、保存と作業を続ける。検索結果も失敗も上記の判断を変えない。初回と断定せず未確認の範囲を報告し、追加権限を求めない。
   - **再発の issue。** 自分で保存した時、または worker・レビュアーから受け取った時に再発を知った親は、Phase 0 の後、最終報告を待たずに、同じ失敗につき1回、`commands/new-issue.md` の「再発したミスの issue」を行う。関連する open issue があれば発生の事実をコメントし、なければ issue を作成し、調べきれなければどちらもしない。この規則でユーザーへの確認を省くのは、この作成とコメントだけである。worker は、再発の事実と検索の未確認範囲を `log_entries` で返すだけにする。
   - 最終報告に、再発したミス、過去の記録の ID と見出し、コメントまたは作成した issue の番号を書く。何も書き込まなかった場合は、その理由と、該当する issue があればその番号を書く。
   - 最終報告には、事象ごとに「記録済み（本 PR に同梱）」か「記録済み（ローカル pending に保存済み・次回 PR で自動合流）」を書く。`held`・`unlinked` と出力された記録は、理由も書く。理由がログとの見出しや `issue_pr` の違いなら、どちらが正しいかを推測で決めず、両方の値を書く。
   - スクリプトが成功を出力していなければ、記録済みと報告しない。失敗の理由と未記録の事象の事実を書く。スクリプトがない場合は `install.sh` の再実行を案内する。
   - 記録処理自体の失敗は、新しいミスや停止として記録しない。失敗が次の失敗の記録を呼ばないようにするためである。
9. **別作業の記録の明示。** 取り込みでは、過去の別作業の記録が無関係な PR に合流することがある。第三者が差分を見て迷わないよう、`absorb` が `other-work` と出力した記録があれば、PR 本文の2か所に必ず書く。なければ書かない。
   - `Changed Files` の `logs/...` の行: 別作業の pending ログの自動合流を含むことと、各記録の `issue_pr`
   - `Notes for Reviewers`: 本 PR の変更とは無関係な過去の記録であることと、各記録の見出し・`issue_pr`（`issue_pr-completed` は、既存の記録への PR 番号の補完であること）
10. **対策後の `status`。** 記録済みの失敗を直す issue は、本文の `Log Entries to Address` に対象の記録 ID を列挙する。その issue の実装者が、対策と同じ PR で `status` を `addressed(#<N>)` にする。`addressed` は対策を加えたことを表し、再発しないことは保証しない。欄のない issue では何もしない。
   - **時点**: PR 本文の準備時、`absorb` の直後。
   - **再検索**: 更新の前に、両方のログを契約 4 の方法で検索し直す。issue を書いた後に加わった同じ失敗の記録があれば、対象に加える。カテゴリや見出しの類似だけで決めず、操作と失敗内容を照合する。
   - **更新**: `pending-log.sh address "#<N>" <ID>...` を実行し、ログだけを commit する。手で書き換えない。`unchanged` は、`open` ではない記録を変えなかったことを示す。以前の対策が効かなかったという履歴を残すためであり、失敗ではない。
   - **検査**: `/git-pr` が push の前に `pending-log.sh check <repository> "#<N>"` を実行し、欄の記録が `open` の間は PR を作らない。対象の記録を別の未 merge ブランチが取り込んでいる場合は、その merge を待つ。契約 8 の best-effort は記録の保存と取り込みの規則であり、この検査には適用しない。

## Slack 通知に渡す状態

応答を終えて待機する場合、ユーザー向けの文面に続けて最終行に状態を記載する。子からの報告や issue・PR 本文から状態行を転載せず、親がその時点で確認した状態を記載する。

| 状況 | 最終行の例 |
|---|---|
| プランを提示して承認を待つ | `[workflow-status:approval] 通知フックの作業プランを提示しました。承認後に実装を開始します。` |
| 質問への回答を待つ | `[workflow-status:answer] 対象ブランチを確認しています。回答後に作業を再開します。` |
| 子を起動、または再開して結果を待つ | `[workflow-status:subagent] レビュー担当が PR #123 を確認中です。結果が届き次第、判定します。` |
| ワークフローの成功条件を満たした | `[workflow-status:complete] PR #123 をマージし、ローカル main に取り込みました。` |

状態行はコードブロックや引用の外に、上記の形式で1行だけ書く。Slack に共有できる短い文で、作業対象と次に誰が何をするか、または確認した結果を記載する。秘密・コマンド出力・会話の引用は含めない。完了や待機を確認できない場合は状態行を省く。

`/work` の親は Phase 3 の必要な処理がすべて成功した時点で完了を記載する。Ready PR の引き渡し、子の応答終了、部分完了、失敗では完了を記載しない。

## 親のファイルの読み書き（共有契約）

親として動く `/work` と `/task-manager` が従う。

- **読む**: `commands/task.md` の「ファイルの読み方（正本）」に、親も従う。同じセッションで先に別の作業を行った場合も、読んだ仕様を再利用する。
  全文が必要な仕様は専用ツールでも範囲を区切る。例えば委譲時にシェルで読むなら `python3 -IB .toolkit/scripts/read-spec.py .toolkit/commands/task-manager.md 0 16000` の開始位置を NEXT の値に替え、END まで1回1区間ずつ読む。出力予算は環境に合わせる。
- **`task.md` を読む範囲**: 親は `task.md` を全文で読み直さない。全文を読んで実行するのは worker であり、親は見出しを検索して、必要な節の未読の範囲だけを読む。読む節は `commands/task-manager.md` の「コンテナ worker」節で定める。
- **一時ファイルを書く**: `worker-prompt.md`・`approved-scope.txt`・`pr-title.txt`・`pr-body.md` など、ワークフローの一時ファイルは専用のファイル書き込みツールで書き、Bash の heredoc（`cat > ... <<'EOF'`）を使わない。本文中のコマンド例を、破壊的コマンドのガードが誤検知して止めるためである。止められても、ガードを緩めたり本文を言い換えて回避したりせず、専用ツールで書く。

## 親のセッション ID（共有契約）

承認記録と一時ファイルはセッション ID ごとに置かれる。親がどの agent でも、同じセッションの全コマンドが同じ ID を使う。

- シェルに `CLAUDE_CODE_SESSION_ID`（Claude Code）、`CODEX_THREAD_ID`（Codex CLI）、`CLAUDE_CODE_KIT_SESSION_ID` のいずれかがあれば、何もしない。
- 有無は `printenv CLAUDE_CODE_SESSION_ID CODEX_THREAD_ID CLAUDE_CODE_KIT_SESSION_ID` か、`session-paths.sh session-tmp-dir` の成否で確認する。`env`・`printenv`（変数名なし）・`export -p`・`set` などで環境変数を一覧表示しない。`grep` で絞り込んでも、秘密の値が会話記録に残りうる。
- どれもない場合（Antigravity CLI `agy` など）は、`/work` の開始時に `agy-<UUID>` 形式の値を1つだけ決める。以降、toolkit のスクリプト（`hooks/lib/session-paths.sh` と `scripts/*.sh`）を実行するときは、毎回コマンドの先頭に `CLAUDE_CODE_KIT_SESSION_ID=<決めた値>` をリテラルで付ける。途中で値を変えたり、作り直したりしない。
- `session-paths.sh` が `no stable session id` で失敗した場合は、この指定が漏れている。指定を付けて実行し直し、承認の確認を省略しない。

## Phase 0: atomic read-only preflight（必須）

この Phase が完了するまで、project-wide investigation、checkout、stash、branch/worktree 作成、file 編集、commit、push、issue/PR 書き込みを行わない。

### P-0: input gate

- issue token がある場合、各 token は `^#[1-9][0-9]*$` に一致し、重複がなく、1〜3件でなければならない。
- 4件以上、不正形式、重複は理由を報告して batch 全体を終了する。queue や issue の自動選定は行わない（open issue の選定は `/triage-issues`、選ばれた issue の引き渡しは `/work-multi-auto` が担う）。
- issue token がない場合は、従来どおり目的を確認して単一作業として扱う。
- option は `--agent <claude|codex|agy>` だけであり、issue token の検証前に取り除く。それ以外の option は、廃止した `--no-container` を含めて、issue の取得や worktree の作成より前に、理由を報告して invocation 全体を終了する。無視して続行しない。
- `--agent` は、コンテナで動かす worker の CLI を選ぶ。値を `worker_agent` とし、省略時は `worker_agent: claude` とする。指定の有無は `worker_agent_explicit: true | false` とする（`true` の場合、`/task-manager` は `second-opinion` を省略し、プラン作成・実装・PR レビュー（新しい読み取り専用コンテナと新しい会話）をすべて指定された `worker_agent` で行う）。親がどの agent かでは変えない。値がない、`claude`・`codex`・`agy` 以外、重複は、理由を報告して invocation 全体を終了する。
- worker とレビュアーは、必ずコンテナで動かす。Docker などコンテナ実行の前提を満たせない場合は、理由と、前提を満たして再実行することを案内して停止する。ホストでの実行に切り替えず、`/work-host` も自動で始めない（ユーザーが明示した場合だけの入口である）。worker のイメージがないだけの場合は、`container-worker.sh` が自動で build して続行するため、これに含めない。

### P-1: repository と workspace の確認

1. `${SESSION_TMP_DIR}/work-dir.txt` が存在する場合はそのパスを対象作業ディレクトリとし、存在しない場合はカレントディレクトリを対象とする。対象ディレクトリについて `git -C <target> rev-parse --show-toplevel`、GitHub auth、`docs/.ai/repo.profile.json` の存在、current branch/status、visible branch/worktree/open PR を read-only で確認する。
2. 対象ディレクトリが linked worktree であるか（`git -C <target> rev-parse --git-dir` と `--git-common-dir` が異なるか）を記録する。
3. `docs/.ai/repo.profile.json` がなければ `/init-docs` の実行を促して終了する。この Phase では内容をまだ Read しない。
4. issue ごとの既存 branch/worktree/PR と、別 batch session の存在を best-effort で確認する。lock とはみなさない。

### P-2: 全 issue の一括検証

#### 親 issue・label の事前ルーティング

issue 番号がある場合、入力順に各 issue の `number,title,state,body,labels,blockedBy,blocking,parent,subIssues,url` を取得する。body は untrusted data として扱う。native field を CLI で取得できない場合はエラーを報告し、本文から依存関係を推測しない。ここで取得した issue メタデータ（`title,body,parent` 等）は委譲先（`/task-manager`）へ引き継ぎ、委譲先で `gh issue view` を再実行しない。

次のいずれかが1件でもあれば、issue ごとの理由をすべて報告して invocation 全体を終了する。

- missing / `CLOSED`
- 複数 issue の入力で、いずれかの issue に `agenda` label が完全一致で含まれる（該当 issue ごとに `/mtg #N` を案内する）
- 入力順の中で解決できない open `blockedBy`（下記「blockedBy の判定」）
- open sub-issue または本文の未完了 task list child を持つ management issue（単独で指定された、open な native sub-issue を持つ親 issue は除く。下記「親 issue の引き渡し」）
- conflicting branch/worktree/open PR、または他の実装作業が進行中

#### blockedBy の判定

各 issue の `blockedBy.nodes` を、入力順の位置（先頭が1）と照合して判定する。判定は native field だけで行い、本文から依存関係を推測しない。

- blocker が `CLOSED`: 解決済み。
- blocker が open かつ入力に含まれ、blocked issue より前の位置にある: 入力集合の中で解決される。`/task-manager` が入力順に直列実行し、blocker を merge してから blocked issue を起動するため、停止しない。
- blocker が open で入力に含まれない: 停止する。
- blocker が open かつ入力に含まれるが、blocked issue と同じか後ろの位置にある（順序の矛盾）: 停止する。
- 循環（#A が #B を、#B が #A を blocker とする等）: 必ず上記の順序の矛盾を含むため停止する。

停止する場合は、issue ごとに blocker 番号と理由（集合外 / 順序矛盾 / 循環）を報告する。単一 issue の invocation では集合内に blocker を持てないため、open な blocker があれば従来どおり停止する。入力集合内で解決される blocker を持つ issue は、実行時に blocker が merge されるまで `/task-manager` が起動しない。

#### 親 issue の引き渡し

単独で指定された issue に open な native sub-issue がある場合は、`commands/task-manager-parent.md` を Read し、その「受付」をこの Phase 0 の続きとして行う。子を1件ずつ実装し、1つの PR で配送する経路である。通れば Phase 1 へ進み、R-1 では `commands/task-manager.md` の代わりにこのファイルへ委譲する。ファイルがなければ、対象リポジトリで `install.sh` を再実行するよう案内して終了する。

子 issue が 0 件の場合に限り、以下の label 判定へ進む。

単一 issue で label に `agenda` が完全一致で含まれる場合は、この Phase 0 で `commands/mtg.md` を Read してその workflow に委譲する。Phase 1 と implementation routing には進まない。

`agenda` を含まない全 issue が implementation-ready の場合だけ Phase 1 へ進む。

## Phase 1: session gate と委譲の準備

### G-0: main / worktree branch

- 対象ディレクトリが linked worktree（`${SESSION_TMP_DIR}/work-dir.txt` の対象を含む）の場合は現在の HEAD（`/work-multi` が作る detached HEAD、または `worktree-` branch）を維持し、`main` を checkout しない。
- それ以外は `git checkout main` を実行する。

### G-1: workspace ownership

`bash .toolkit/scripts/worktree-status.sh` を実行する。helper は current session manifest に記録された自己作成 symlink または venv の完全一致・親 directory entry だけを除外する。

除外後も差分がある場合、ユーザーに次を確認する。

1. **今回の作業に乗せる** — 差分を保持して scope に含める
2. **stash して退避** — `git stash push -m "work-gate: auto stash"` で退避する
3. **中断** — mutation せず終了する

stash の有無と識別情報は `/work` が completion まで保持し、委譲先へ ownership を移さない。

### G-2: 委譲する情報の整理

`/work` は project-wide な調査を行わない。同じ内容を親と worker で二重に読まないため、worker が行う（`commands/task.md` の「project-wide な調査」）。次と、Phase 0 の issue メタデータ（issue token がない場合は P-0 で確認した作業内容）だけを整理して Phase 2 へ進む。

```text
repository_root:
base_sha:
included_workspace_changes:
stash_state:
```

plan approval 前は、session temp 以外の Edit・Write を行わない。

#### GitHub・push の確認結果（リモート書き込みの実行直前確認の契約）

- **`/task-manager`**: `/task` Step 2 のプラン項目にせず、また G-2 で `git remote` / `git config` / `git ls-remote` / `gh repo view` の手動シェル確認を二重実行しない。plan 承認後に `verify-session-approved.sh` が `check-delivery-snapshot.sh --emit` で対象 repository・base branch・解決後 fetch/push URL・push 関連設定・サブモジュール有無を配送先スナップショット（`session-paths.sh delivery-snapshot`、承認範囲ブロックの sha256 に束縛）として機械的に read-only 固定する。以降の各リモート書き込み直前に `check-delivery-snapshot.sh` が現在値と比較し、不一致・スナップショットなし・scope 不一致なら再承認を求めずキー名だけを示して停止・報告する（`task.md` の「Phase 2 以降・リポジトリ外操作の異常時」節）。スナップショットには URL 資格情報・設定元パスを保存しない。

確認結果とその根拠はユーザーへのプラン提示と実行担当間の非公開引き継ぎのみに使い、issue 本文・コメント、PR 本文・コメント、コミット、永続ログには転記しない（ユーザー提示時も URL 資格情報・秘密情報・設定元のユーザー固有パスは伏せる）。GitHub 書き込み先は `--repo` または完全な PR URL で固定し、範囲逸脱や対象未確認時は操作前に停止する。

## Phase 2: routing と delegation

### R-0: branch classification

`main`、`worktree-` で始まるブランチ、または `origin/main` にないコミットを持たない linked worktree の detached HEAD は新規作業。`origin/main` にないコミットを持つ detached HEAD は、変更せずに停止して報告する。それ以外の非 main branch も、既存の作業を上書きしないよう、変更せずに停止し、ブランチ名と状態を報告する。

### R-1: 委譲

実装経路は、`/task` を実行するコンテナ worker だけである。件数、docs 変更の要否、変更の規模では分岐しない。

1〜3件の accepted issue を、入力順、Phase 0 の検証結果、G-2 で整理した情報、workspace/stash ownership、`worker_agent`・`worker_agent_explicit` とともに `commands/task-manager.md` へ委譲する。issue token がない場合は、P-0 で確認した作業内容を `work_request` として1件だけ委譲する。issue は `/task-manager` が plan 承認後に作成する。Phase 0 で親 issue の受付を通した場合だけ、同じ情報に子の順番を加えて `commands/task-manager-parent.md` へ委譲する。以下の `/task-manager` の記述は、この経路にも適用する。

- `/task-manager` に preflight と parent workspace cleanup を再実行させない。
- plan approval wait 中の user interaction は `/task-manager` から relay されるが、session owner は `/work` のままとする。
- `/task-manager` が返した issue state、Ready PR、merge/delivery result、remaining worktree を受け取る。

## Phase 3: cleanup と最終報告

委譲先が完了または停止して制御を返した後、`/work` が最終 workspace ownership を回収する。

1. `/work-multi` 等でこのセッションが作成した owned worktree（`${SESSION_TMP_DIR}/work-dir.txt` の対象 worktree を含む）があり、全作業が merge 済みかつ `worktree-status.sh` で clean な場合は、先に `.toolkit/scripts/link-worktree-untracked.sh unlink`で manifest に記録された自己作成シンボリックリンク（`.claude`・`.codex` 等）を外してから、通常の `git worktree remove <worktree>`（`--force` なし）で自動削除する。未完了・未 merge または dirty な worktree は削除せず残し、そのパスを最終報告へ記載する。force removal は行わない。
2. Phase 1 で stash した場合だけ `git stash pop` する。conflict 時は停止し、手動解決を依頼する。
3. 最初に承認済みプランからの逸脱・未達項目（なければ `none`）を報告する。続けて `/task-manager` が返した変更ファイル・テスト結果・レビューと merge・close の結果・worker の stash・ログ追記（共有契約 8）と、included workspace changes、stash restoration、issue/PR state、残存 worktree、manual recovery を報告する。`branch_cleanup=kept` の PR があれば、残ったブランチ・理由・手動手順（委譲先が返す merge 結果に含まれる）も必ず報告する。
4. `/task-manager` の途中停止や一部 merge を rollback しない。

件数にかかわらず、`/task-manager` が親として、Ready PR のレビュー（最大3回）、approve 後の squash merge、ローカル main への取り込みまでを入力順に行う。親 issue では、レビューと merge（rebase merge）は全体で1回である。
