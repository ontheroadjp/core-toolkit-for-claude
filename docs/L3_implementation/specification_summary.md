# Specification Summary

## 対象

このサマリは、`components/commands/`、`components/skills/`、`components/hooks/`、`components/templates/`、`components/playbooks/`、`components/principles/`、`site/`、CI の現在の実体を、確認できた範囲で整理する。

根拠: `rg --files -uu -g '!.git/**'`, `docs/.ai/repo.profile.json`

## Workflow adapter model

`components/commands/*.md` が workflow の Source of Truth であり、`components/skills/*/SKILL.md` は Codex が同じ workflow を利用するための薄い adapter である。各 wrapper は対応 command を完全に Read してその定義に従うこと、独自の再解釈・簡略化・他 workflow との統合を行わないことを要求する。user-controlled workflow の wrapper は explicit user request による開始を示し、internal workflow / stage や `coding-*` capability の呼び出し権限と区別する。

この構成は command directory を全面移行するための暫定互換層ではなく、Claude Code と Codex の公開機構を分けながら workflow definition を一元化する実装である。

根拠: `components/skills/work/SKILL.md:1-30`, `components/skills/task-manager/SKILL.md:1-31`, `docs/.ai/repo.profile.json`

## Command Specifications

### `/work` (`components/commands/work.md`)

単一 issue と2〜3 issue の通常の implementation entry（ユーザーが明示した場合だけ使う復旧用の入口は `/work-host`）。Phase 0 は token、repository/auth/profile、全 issue の state・exact label・native dependency（入力順で先行する issue が blocker の場合は解決済みとみなし、集合外の open・順序矛盾・循環のみ停止）・management child・conflicting work を read-only で検証し、1件でも invalid なら project-wide investigation や mutation より前に invocation 全体を停止する。単独で指定された issue に open な native sub-issue があれば、`task-manager-parent.md` の受付を続けて行い、通れば `/task-manager` の代わりにそこへ委譲する（「親 issue の配送」節を参照）。親と他の issue の混在と、本文の task list だけを持つ親は停止する。親 issue の扱いを判定した後、適格な単一 issue に完全一致の `agenda` label があれば Phase 0 で `/mtg` へ委譲する。複数入力で1件でも該当すれば、該当 issue を報告し、調査や変更操作の前にバッチ全体を停止する。

preflight 通過後だけ main/worktree branch（`${SESSION_TMP_DIR}/work-dir.txt` がある場合はその対象ディレクトリを linked worktree として扱い、`main` を checkout せず現在の HEAD を維持する）と dirty workspace を扱う。project-wide な調査は worker が行うため、`/work` は行わない。件数、規模、docs 変更の要否にかかわらず、issue metadata（または issue 番号のない1件の作業内容）と workspace/stash ownership を internal `/task-manager` へ渡し、実装はコンテナ内の `/task` worker だけが行う。ホストで実装する経路は持たない。復旧には独立した `/work-host` があり、二重の実装経路を保つと計画・実装・レビューの分岐が増えるためである（issue #739）。委譲後の Phase 3 cleanup では、全作業が merge 済みかつ `worktree-status.sh` で clean な owned worktree について、先に `link-worktree-untracked.sh unlink` で manifest 記録済みの自己作成シンボリックリンクを外してから、`--force` なしの `git worktree remove` で自動削除し（未完了・dirty な worktree は残してパスを報告）、自ら作成した stash の復元も `/work` が行う（issue #668）。新規作業とみなすのは、`main`、`worktree-` で始まるブランチ、`origin/main` にないコミットを持たない linked worktree の detached HEAD である。それ以外のブランチでは、既存の作業を上書きしないよう、変更せずに停止して報告する（issue #739）。`branch_cleanup=kept` で残ったブランチは、理由と手動手順を最終報告に含める（issue #688）。queue、自動 issue 選定は扱わず、`/work-multi-auto` が担う（issue #693）。

G-2 は、`verify-session-approved.sh`（`check-delivery-snapshot.sh --emit`）が配送先スナップショットを機械的に固定するため手動シェル確認を二重実行せず、Phase 0 で取得した issue メタデータ（`title,body,parent` 等）を委譲先へ引き継いで `gh issue view` の再実行を省く（issue #583）。リモート書き込み前の照合で配送先に変更があれば、再承認を求めずキー名だけを報告して停止する。実装経路を1つにしたのは、規模による分岐と、途中で経路を移る手順をなくすためである（issue #628）。issue のない作業では、`/task-manager` がプラン承認後に issue を作成する。

親として動く `/work` と `/task-manager` のファイルの読み書きは、`work.md` の「親のファイルの読み書き（共有契約）」が正本である。読み方は `task.md` の「ファイルの読み方」に従う。全文を読むのは worker なので、親は `task.md` の必要な節だけを読む（節は `task-manager.md` で定める）。ワークフローの一時ファイルは、Bash の heredoc ではなく専用のファイル書き込みツールで書く。本文中のコマンド例を `guard-destructive-cmd.sh` が誤検知して止めるのを、ガードを緩めずに防ぐためである（issue #653）。

#### ミス・停止の記録

ミスと停止の記録は、CI 待ちを増やさずに必ず残す。`work.md` の「ミス・停止ログへの自動追記（共有契約）」が正本で、`/task`・`/task-manager`・`/review-merge` が従う。

- **経路は1つ**: どの場面の記録も、まず `pending-log.sh add` で共有 Git ディレクトリの pending に保存し、作業ブランチが `absorb` でログへ取り込む。ログへ直接書くと、PR が閉じられたときに記録が失われるためである。保存先の構成は `docs/L3_implementation/intermediate-files.md` にある。
- **消す条件**: pending を消すのは、同じ見出しと `issue_pr:` の記録が `origin/main` に入ったことを確認した後だけである。どちらかが違えば、正しい発生元を失わないよう上書きも削除もせず、`held` として差異を表示する。途中で中断しても、次の実行で欠損も重複もなく収束する。
- **番号待ち**: PR 番号のない記録は、`origin/main` に入った後も、保存した作業のブランチがある間（ブランチ作成前の記録は30日間）残す。並行する別の PR が先に取り込んで merge されても、後から番号を補えるようにするためである。
- **並行作業**: 全操作は共有ストアのロックを取って1つずつ動く。重複の確認と保存を一体にし、同じ事象の並行保存を1件にするためである。ロックはカーネルがプロセスの終了時に解放するので、残らない。記録は、取り込んだブランチの名前の下へ移す。そのブランチが残っている間は、他のブランチは取り込まず `held` と表示する。ブランチが消えて `origin/main` にもなければ、次の作業ブランチが引き継ぐ。
- **push の条件**: 固定する head は、`approve` 済みでこれから merge するものだけである。`fix` と修正可能な `ci_failed` では、修正の push にその回の記録を含める。修正のない回・停止・merge 後の事象では、ログのためだけに push せず、保存で完了とする。
- **発生元の識別**: `issue_pr:` は保存時に形式を検証し、PR 作成後の事象には PR 番号を必須とする。PR 作成前の記録は、PR の作成直後に `link` で番号を補う。1つの issue に複数の PR があると、issue 番号だけでは発生元の PR を特定できないためである。記録には、保存した作業（作業ブランチ、作成前ならセッション）を残す。ID なしの `link` はこれを照合し、他のブランチが取り込んだ後の記録も補う。同じ issue でもこの作業の記録と確認できないものは、補わずに `unlinked` と表示する。`absorb` の本作業・別作業の分類も、PR 番号のない記録では同じ照合を使う。同じ issue の並行作業の記録に、誤った PR 番号を付けないためである。コンテナ worker は親のセッションを知らないので、親が保存した記録は、親が渡した ID を `link` に指定して作業ブランチへ引き継ぐ。別の存続中のブランチが保存した記録は、ID を指定しても拒否する。補うのは情報の追加だけで、設定済みの番号は変えない。
- **別作業の記録の明示**: `absorb` は、本作業と別作業の記録を区別して表示する。別作業の記録があれば PR 本文の `Changed Files` と `Notes for Reviewers` に書き、`/review-merge` は未申告を `blocking` とする。
- **コンテナの境界**: 承認前の worker とレビュアーは Git ディレクトリに書き込めない。権限は広げず、事象を回答で返して親が保存する。
- **失敗**: 記録の失敗は作業の判定を変えない。記録済みとは報告せず、理由と未記録の事象を示す。記録処理自体の失敗は、記録の対象にしない。

根拠: `components/commands/work.md:1-191`, `components/scripts/pending-log.sh`, issue #400, issue #583, issue #628, issue #653, issue #739

### `/work-multi` (`components/commands/work-multi.md`)

`/work` と全く同じワークフローを、標準の `git worktree add` で作成した専用の linked worktree 内で実行する、親エージェント非依存（Claude Code・Codex CLI・`agy` 共通）の並行セッション利用向け opt-in 入口（issue #296, #668）。最初に `/work` P-0 の option の規則だけを適用し、受け付けない option があれば、残骸を作らないよう worktree の作成前に終了する（issue #739）。続いて Step 0 でセッション ID と `SESSION_TMP_DIR`・`ORIGINAL_WORKDIR` を確定し、元リポジトリの兄弟ディレクトリ `<parent>/<repo>-worktree-N`（ディレクトリが存在せず、`git worktree list` にも登録されていない最小の連番 N）を `git worktree add --detach ... origin/main` で作成する。worktree 用の一時ブランチは、削除されずに残るため作らない（issue #688）。作成した worktree の絶対パスを `${SESSION_TMP_DIR}/work-dir.txt` に書き込むことで、親側の全 toolkit スクリプト（`verify-session-approved.sh`・`check-delivery-snapshot.sh`・`merge-pr.sh`・`worktree-status.sh`・`link-worktree-untracked.sh`・`container-worker.sh`・`pending-log.sh`）が一貫してこの worktree を対象とする。これらは通常 `ORIGINAL_WORKDIR` で実行するが、`work-dir.txt` が指す worktree の中で実行しても、同じセッション状態を使う（解決規則は `session-paths.sh` の節を参照。issue #759）。インストール済みの `.claude`・`.codex` ディレクトリは lazy linker の `prepare` 後に `link-toolkit` で元リポジトリから worktree へシンボリックリンクして manifest に記録し、その他の untracked/ignored path は必要になった path だけを `link <relative-path>` で作成し manifest に記録する。リンクの直後に `check-toolkit` で、使う可能性のある agent の資産を検査する（`--agent X` は `X` だけ、`second-opinion` を省略し `<X>` のみで計画・実装・PR レビューを行うため。指定がなければ3つすべて）。不足があれば `/work` へ進まず、worker を起動せずに報告して終了する（issue #719）。lazy link した path は読み取り専用であり、単独・並行を問わず symlink 経由で書き換えてはならない。書き込みが必要な path は link 前に worktree 内へ独立して作成する。venv/.venv だけは `link` の対象外で、`venv <relative-path>` サブコマンドを使う（issue #374）。basename が `venv`・`.venv` でない・path が既存・`.gitignore` で ignore されていない、のいずれかに該当すると拒否し、通過した場合のみ `uv`（無ければ `python3 -m venv`）で symlink ではない実体の仮想環境を worktree 内に構築する。構築した venv/.venv は書き込み境界の対象外で自由に書き込んでよく、symlink と同じ manifest に記録されて `worktree-status.sh` の除外対象になる。`worktree-status.sh` は `work-dir.txt` とその manifest を使い、後続の `components/commands/work.md` G-1・`components/commands/task.md` Phase 2 から自己作成 symlink（および venv 実体）を自動除外する。`/work-multi` で作成した worktree でも、`/work` と同じく必ずコンテナ worker で実行し、`--agent` はそのまま引き継ぐ。親 issue の検出と専用の経路への引き渡しは `components/commands/work.md` に一元化し、`work-multi` は worktree 準備後に同ファイルを一字一句そのまま実行する（ゲート・ルーティングロジックは重複定義しない）。完了時の clean かつ merge 済みの worktree 削除は `/work` Phase 3 が担う。

根拠: `components/commands/work-multi.md:1-145`, `install.sh:24-29,264-291`, issue #374, issue #668, issue #688, issue #719, issue #739

### `/task-manager` (`components/commands/task-manager.md`)

`/work` から validation 済みの1〜3件の issue（または issue 番号のない1件の作業）、base SHA、workspace/stash ownership を受け取った場合だけ動作する internal orchestrator。preflight、project-wide investigation、task implementation contract、parent cleanup は行わない。`/work` から始まるすべての作業で、push、PR 作成、レビュー・merge のループを親として所有する唯一の仕様である（issue #739）。

issue を入力順に完全直列で1件ずつ処理する（`MAX_TASK_WORKERS = 1`）。各 `#k` の起動前に共有 working tree を latest `origin/main`（`#(k-1)` の squash commit を含む）へ fast-forward し（`main` を checkout できない linked worktree では `git checkout --detach origin/main` を使う）、その SHA を `Base SHA` として、解決済みの command root パスとともに payload で渡し、コンテナ worker に `components/commands/task.md` を完全に実行させる。per-issue worktree は作らず、worker は plan 承認後に共有 working tree 上で作業ブランチ `feat/<issue-number>-<slug>` を作る（別 worktree なし、branch の付け替えなし）。investigation・planning・実装がすべて直列で、`#(k+1)` の worker は `#k` が `origin/main` に squash merge されて `completed` になってから起動する。plan approval は issue 単独で relay し（Ready PR の人間承認ゲートはなく、独立したレビュアーのレビューが代替）、複数 issue の gate を1プロンプトに束ねず、まとめ承認も求めない。cross-issue の待ちは「`#(k+1)` 起動 = `#k` の merge 完了」の1つだけ。承認時は、worker が返した内部プランの要約だけを `task.md` の提示形式で見せ、全文は保持して求めに応じて表示する（issue #610）。container handoff を受けると、親が push と Ready PR の作成を行い、`commands/review-merge.md`（`caller_mode: task-manager`）を最大3回（`rebuttals` による再評価を含む）まで呼び出し、`changes_requested` の blocking 指摘は一次証拠に基づき `fix`（新しい会話の修正 worker に修正・commit させ、親が `check-delivery-snapshot.sh` で検証して同 PR へ push）/ `rebut`（一次証拠を `rebuttals` に添えて1回限りの再評価を依頼。観点 6 は反証不可。未解消なら停止して人間へエスカレーション）/ `hold`（停止して人間へエスカレーション）に分類し、各指摘の1行 disposition ログを PR コメントへ記録する（issue #574）。修正可能な `ci_failed` も同じ手順で修正・push して再試行し、completion/failure/head/PR/worktree state を `/work` へ返す。直列化による短縮は目的でなく、batch のコストは逐次 `/work` 以下に保つ（3 issue の wall time は概ね 3×）。#412 の approved-head chain は実測の squash divergence conflict を受けて issue #414 で撤回した。final batch docs PR、Draft-only pipeline、persistent batch state は持たない。

worker が中断を勧めている場合（`/task` の節を参照）は、通常の承認の質問の代わりに、中断して上流を先に直すか、範囲内の案で進めるかを尋ねる。状態は `awaiting_plan_approval` のまま扱う。中断が選ばれたら、worker を再開せず、リポジトリも変更しないで `/work` へ返す。その issue は `completed` にならないため、後続の issue も起動しない（issue #681）。

`/work` へ返す前に、親は上流の修正の issue 作成と、元の issue をそれにブロックさせる native `blocked_by` の設定を提案する。中断の選択は作成の承認とみなさず、書き込みの前に、上流 issue の形態と理由・ドラフト・ラベルと `blocked_by` の設定をまとめて提示し、1回の承認を得る。`/new-issue` は作成前の確認を行わないため、この承認は `task-manager.md` が所有する（issue #756）。断られたら GitHub を変更しない。同じ内容の open issue があれば、作らずにそれを使う。plan が未承認で配送先スナップショットがないため、書き込み先は `--repo` で固定する。`blocked_by` の設定に失敗しても上流 issue は残し、手動コマンドを報告する。元の issue がない `work_request` では、`blocked_by` を設定しない。`pending` ラベルは「実装するか未定」を表すため付けず、上流 issue の `/work` も自動では始めない（issue #750）。

`--agent` を明示指定した場合（`worker_agent_explicit: true`）はプランの比較を常に省略し、`Plan Second Opinion` に `Not run:` 理由を記録して、指定された `worker_agent` が計画・実装・PR レビュー（新しい読み取り専用コンテナと新しい会話）をすべて担当し、第3の agent を起動しない（issue #770）。`--agent` 未指定時の自明でない作業では、親以外の2つの agent に並行してプランを作らせ、親が比べて1つにまとめる（「プランの比較」節を参照、issue #684）。実装を担当しない方の agent を `reviewer_agent` として記録し、再評価を含む全ラウンドで `review-merge.md` に渡す。比較しなかった場合や、比較でレビュアーが決まらない場合は `agy` を渡す（issue #712）。`none` を渡さないのは、親が `agy` のときに、レビューがホストのサブエージェントへ切り替わるのを防ぐためである（issue #739）。

Phase 3 の修正（`fix` と修正可能な `ci_failed`）は、1回ごとに、実装者と同じ agent の新しい会話（`container-worker.sh start --approved`）で行う。この時点で必要なものはブランチと PR にそろっており、計画・実装・`/docs-sync` の会話を再開すると、古い文脈と実装時の思い込みも引き継ぐためである。修正 worker には、issue と完了条件、ブランチと `Base SHA`、承認済みプランの要約、修正の回数と前回までの要約、今回の指摘または CI の失敗、pending の記録の ID だけを、固定の payload（`Role: container fix-worker`）で渡す。計画から `/docs-sync` までは、これまでどおり1つの会話で続ける。修正 worker が失敗し、ユーザーが続行を指示した場合は、その修正の会話を再開する（issue #768）。

GitHub・push の確認は plan 項目ではなく実行直前の確認契約で、書き込みが承認範囲から外れる場合は書き込み前に停止して報告する。

根拠: `components/commands/task-manager.md:1-303`, issue #400, issue #406, issue #408, issue #414, issue #649, issue #653, issue #681, issue #684, issue #691, issue #712, issue #739, issue #750, issue #756, issue #758, issue #768, issue #770

### 親 issue の配送 (`components/commands/task-manager-parent.md`)

open な native sub-issue を持つ親 issue を、子ごとに実装し、1つの PR で配送する内部手順（issue #775）。「子」は、open な sub-issue のうち `pending` ラベルのないものを指す。`/work`・`/work-multi` からだけ到達し、スキルはない。子ごとの PR 作成・レビュー・CI・merge の繰り返しをなくしつつ、1 issue を1つの作業単位とし、worker の文脈を子ごとに新しく保つためである。親に固有の手順だけを持ち、worker の起動、プランの承認、レビューのループは `task-manager.md` を参照する。単独の issue の実行では読まない。

- **作業対象の確認**: `pending` は実装するか未定の提案を表すため、その sub-issue は対象外とする。変更前に、件数と、作業対象・対象外の一覧を示す。対象外があれば、承認されるまで進まない。なければ質問せずに続ける。この承認は選定だけを決め、子ごとのプラン承認に代わらない（issue #777）。
- **受付**: 子を native `blocked_by` の順、制約がなければ sub-issue の順に並べる。子が1件もない場合、今回の子に含まれない open blocker（対象外の sub-issue を含む）、循環、`agenda` の子、open な sub-issue を持つ子、競合するブランチや PR があれば、変更前に停止する。件数の上限はない。
- **ブランチ**: 最初の子の承認後に、`origin/main` から `parent/<親番号>-<slug>` を作る。子の worker はその先端から `feat/<子番号>-<slug>` を作る。子の計画中は先端に detach しておく。ブランチ上で保存した pending の記録は、次の子の worker に引き継げないためである。
- **子の実装**: プランの承認と worker は子ごとに新しくする。`/docs-sync` などの比較元は `main` ではなく子の `Base SHA` とし、先行する子の差分を数えない。
- **取り込み**: コードブロック `take-sub-issue` が、`git merge --squash` で子ごとにちょうど1コミットにする。commit の前に内容が子と一致することを確かめ、済んだ手順は飛ばすため、中断後も同じコマンドで続けられる。
- **失敗**: 子が失敗したら push も PR 作成もせずに停止する。取り込み済みの子は親ブランチに残り、再開・取り込み済みの分だけの配送・終了をユーザーが選ぶ。
- **配送**: PR・レビュー・CI・merge は親で1回だけ行う。修正は、指摘が属する子の agent（特定できなければ最後の子の agent）の新しい修正 worker が行い、親ブランチの末尾に新しいコミットとして加え、`main` にも残る（issue #768）。force push と履歴の書き換えはしない。merge は、子ごとのコミットを一直線に残すため rebase merge とする。
- **close**: 子は PR 本文の `Closes` で閉じる。親は close キーワードを付けず、`/close-issue` が完了条件を確かめて閉じる。対象外の sub-issue は閉じず、それが open の間は親も open のまま残る。
- **子のブランチ**: squash で取り込んだブランチを Git は未 merge とみなすため、残して、最終報告にユーザー用の削除コマンドを載せる。
- **対象外**: 実装履歴を記録しないため、品質ベンチマークの比較対象にならない。pending の記録には子の issue 番号だけが付き、PR 番号は付かない。

根拠: `components/commands/task-manager-parent.md`, `components/commands/work.md:118-122`, `components/scripts/merge-pr.sh`, `tests/commands/test-task-manager-parent.sh`, issue #775, issue #777

### コンテナ worker

`/work` の worker とレビュアーは、必ずコンテナで動く。1〜3件の issue、または issue 番号のない1件の作業（`work_request`）を `/task-manager` が受け取り、`components/scripts/container-worker.sh` で worker の CLI をコンテナ内に起動する。同じ内容を二重に読まないため、`/work` は調査せず、worker が調査する。

`--no-container` は廃止した。`/work`・`/work-multi`・`/work-multi-auto` は、issue の取得、トリアージ、worktree の作成より前に、理由を示して拒否する。Docker 未利用などコンテナ実行の前提を満たせない場合は、理由と、前提を満たして再実行することを案内して停止する。ホスト実行へは切り替えず、`/work-host` も自動で始めない（issue #739）。単独の `/review-merge` の `--no-container` は残る。

| 担当 | 責務 |
|---|---|
| worker（コンテナ内、`task.md` の「コンテナ worker の契約」） | 調査、plan、実装、テスト、`/docs-sync`、commit、PR 文面。GitHub は調査のために読むだけで、書き込みも push もしない |
| `/task-manager`（ホスト） | plan 承認の仲介、issue の作成（issue 番号がない場合）、配送先スナップショットの固定と Phase 1 ガードの解除（worker の再開前）、handoff と Git 状態の照合、push、PR 作成、レビュー・merge |

issue 番号がない場合は、親がプランの承認後に issue を作成し、番号を渡して worker を再開する。コンテナの手順は `task-manager.md` の1か所にある。

`container-worker.sh` は `start` / `resume` ごとに使い捨てのコンテナを1つ動かす。会話はログインと同じ named volume に残るため、コンテナを消しても同じ `session_id` で再開できる。

動かす CLI は `build` / `login` / `start` / `resume` / `review` の `--agent claude|codex|agy`（既定は `claude`、`review` だけ `agy`）で選ぶ。CLI ごとの差はスクリプト内の agent adapter（volume とそのマウント先、toolkit の導入先、login・実行コマンド、指示の渡し方、結果の解析）に閉じ込め、マウント・承認確認・時間制限・後片付けは共通である。会話は開始した agent でだけ再開できる。

`/work` の `--agent claude|codex|agy`（省略時は `claude`）が worker の CLI を決める。P-0 が値を1度だけ検証し、値なし・不正値・重複を拒否する。`/task-manager` は受け取った `worker_agent` を `start` に渡し、応答ヘッダーの `worker_agent` を `session_id` と組で記録して、すべての `resume` に同じ値を付ける（issue #658）。`/work` は、ユーザーが `--agent` を指定したかを `worker_agent_explicit` で伝える。指定がなければ、プランの比較で採用した案の agent が実装する（issue #684）。

worker の CLI は `/work` を動かす親の agent に依存しない。承認記録と一時ファイルはセッション ID ごとに置かれるため、親のシェルに `CLAUDE_CODE_SESSION_ID` も `CODEX_THREAD_ID` もない場合（`agy` など）は、`/work` が開始時に `agy-<UUID>` を1つ決め、toolkit のスクリプトを実行するたびに `CLAUDE_CODE_KIT_SESSION_ID` として渡す。`agy` の hook は `conversationId` を使うため、この ID とは一致しない。そのため hook は承認記録を参照せず通常の確認になり、完了時の自動削除も効かない。正本は `work.md` の「親のセッション ID（共有契約）」である（issue #658）。

| | Claude Code | Codex CLI | Antigravity CLI |
|---|---|---|---|
| Dockerfile の target とイメージ | `claude`、`claude-code-kit-worker-claude:<hash>` | `codex`、`claude-code-kit-worker-codex:<hash>` | `agy`、`claude-code-kit-worker-agy:<hash>` |
| CLI の版 | ホストと同じ版（なければ最新版） | ホストと同じ版（なければ最新版） | build 時点の最新版（公式インストーラーは版を指定できない） |
| volume | `claude-code-kit-worker-config` | `claude-code-kit-worker-config-codex` | `claude-code-kit-worker-config-agy` |
| volume のマウント先（`/opt/worker/` 配下） | `.claude` | `.codex` | `.gemini/antigravity-cli` |
| login | `claude auth login` | `codex login --device-auth` | `agy login --no-browser` |
| `session_id` | 起動前に決める | Codex が最初に出力する `thread_id`。timeout・中断時も出力済みなら返し、未出力なら `unknown` | `init` イベントの `conversation_id`。timeout・中断時の扱いは Codex と同じ |
| 導入の確認 | `.claude/commands/task.md` | `.codex/commands/task.md` | `.codex/commands/task.md`（`install.sh` に `agy` 用の導入先はなく、Codex CLI と共用する） |

共通ツールは Dockerfile の `base` stage にあり（`install.sh` と `merge-pr.sh` が使う PyYAML を含む）、マウントする volume は選んだ agent のものだけである。CLI の認証はサブスクリプションのログインに限り、ホストの API キー環境変数は渡さない。

`start` と `resume` は、調査で PR の議論や issue を読めるように、GitHub のトークンを1つだけ `GH_TOKEN` としてコンテナに渡す。

- **トークンの選択**: `CLAUDE_CODE_KIT_GH_READONLY_TOKEN` が空でなければそれを使い、ホストの `gh` は呼ばない。空か未設定なら `gh auth token --hostname github.com` の値を使う。`gh` がない、未ログインなどで得られなければ、`GH_TOKEN` なしで起動する。
- **権限**: ホストの `gh` のトークンは、権限を絞らずにそのまま渡る。この場合に GitHub への書き込みを防ぐのは `task.md` と worker への指示だけで、技術的な強制はない。読み取り専用のトークンを設定すると、その権限の範囲に収まる。git の認証には設定しない。
- **値の秘匿**: `docker` には値のない `--env GH_TOKEN` を渡し、値は `docker` クライアントの環境変数から読ませるので、プロセスの一覧に出ない。worker の回答と失敗時の出力に含まれる値は `[redacted]` に置き換える。Docker のログには置き換える前の出力が残るため、トークンを渡す実行では `--log-driver none` で記録を止める（接続中のスクリプトは出力を受け取れる）。volume に残る会話ログは置き換えの対象外である。
- **レビュアー**: `review` は信頼できない PR の内容を読むため、トークンを渡さず、ホストの `gh` も呼ばない。
- **Codex CLI**: 名前に `TOKEN` を含む環境変数をコマンドに渡さない設定があり、既定値が版によって異なるため、`start` と `resume` で `shell_environment_policy.ignore_default_excludes=true` を指定する。
- **`gh` の導入元**: Debian の版は現在の GitHub API に対して古いため、`base` stage で GitHub 公式の apt リポジトリから入れる。

Codex の JSONL は、全行が JSON オブジェクトで、`thread.started` が期待する ID の1件だけであり、最後のターンが空でない `agent_message` とともに `turn.completed` で終わり、`turn.failed` がなく、終了コードが 0 の場合だけ `ok` とする。それ以外は `failed` とする。Codex は再試行で回復した `error` と致命的な `error` を JSONL 上で区別しないため、後に `turn.completed` が続き終了コードが 0 なら回復したとみなす。

`agy` は、`-p` では指示を引数でしか受け取らない。そのため `--input-format stream-json` を使い、指示全体を1件の `user` イベントに変換して標準入力で渡す。共有サーバーに接続しないよう `--no-server` を付ける。出力は、全行が JSON オブジェクトで、`init` が期待する ID の1件だけであり、同じ ID の `result` が1件だけ最後にあって、その `status` が `SUCCESS`、`response` が空でなく、終了コードが 0 の場合だけ `ok` とする。イメージでは、トークンのファイル保存を強制し、自動更新を止める（issue #659）。

Claude Code の `start` と `resume` には `--settings '{"attribution":{"commit":""}}'` を付け、既定でコミットメッセージに入る `Co-Authored-By` 行を止める。ほかの CLI では、設定を変えず `task.md` のコミットの規則だけで防ぐ（issue #729）。

見えるホストのパスは次に限る（ホストと同じ絶対パスを使うのは、導入済みの symlink が絶対パスのため）。

- 対象リポジトリ（既定は全体が読み取り専用。承認後に `--approved` を付けた `start`・`resume` だけ書き込み可で、その場合も `$COMMON_GIT_DIR/config`・`$COMMON_GIT_DIR/hooks`・`.claude/`・`.codex/`・`.agents/`・`.agent/`・`_agents/`・`_agent/`・`.gemini/` は、worker の CLI にかかわらず、ホスト側の Git と agent が実行する内容を変えられないよう読み取り専用。`.agents/` とその別名は `agy` がフック・MCP・スキル・ルールを読み込む場所で、`.gemini/config.json` は読み込み先を別のディレクトリへ変えられる。`$COMMON_GIT_DIR/config` 以外がなければ、実行中だけ空のディレクトリを置いて保護する）。linked Git worktree（`git rev-parse --git-dir` と `--git-common-dir` が異なる場合）では、worktree に加えて共通 Git ディレクトリ（`$COMMON_GIT_DIR`、既定は読み取り専用・`--approved` で書き込み可、うち `config` と `hooks` は読み取り専用）とメインリポジトリ（読み取り専用。worktree からメインリポジトリの未追跡パスへの symlink を解決するため）もマウントし、worktree の `.git` ポインタファイルも読み取り専用にする
- toolkit と、`core.hooksPath` の共有 Git フックを含むリポジトリ（読み取り専用。対象リポジトリやメインリポジトリと重複するマウントは排除する）。そのリポジトリがホームディレクトリ自体、またはホーム・対象リポジトリ・メインリポジトリ・toolkit の上位にある場合は、フックのディレクトリだけを渡す。フックのディレクトリ自体が該当すれば起動を拒否する

plan の作成・修正と再承認待ちの間は、worker への指示ではなくマウントで書き込みを防ぐ。`--approved` なしの `start` と `resume` は、承認記録の有無にかかわらず読み取り専用である。`start --approved` は Phase 3 の修正 worker が使う。フェーズ名のサブコマンドにせず直交するフラグにしたのは、汎用の起動スクリプトにワークフローの用語を持ち込まず、実行ログの形式も変えないためである（issue #768）。`--approved` は `check-delivery-snapshot.sh --scope` で、同じセッションに現在の `approved-scope.txt` と一致する承認記録があることを確認し、確認できなければコンテナを起動せず終了コード 2 で拒否する。承認記録は会話ではなくセッションとリポジトリに結び付くため、作業ごとに承認後だけ `--approved` を付けることは `/task-manager` が担う（issue #619）。

コンテナ内は非 root で、権限確認を省略して動く。外向きの通信は制限しない。対象ディレクトリは `${SESSION_TMP_DIR}/work-dir.txt` があればそのパスを使い（非存在時はカレントディレクトリ、不正値は終了コード 2 で拒否）、正規化後の対象リポジトリルートが `$TOOLKIT_ROOT` と一致する場合は `start`・`resume` とも終了コード 2 で拒否する（自己ホスト隔離ガード）。submodule 等の非 worktree な別 Git ディレクトリは引き続き拒否する。結果は `worker_status`（`ok` / `failed` / `timeout` / `interrupted`）・`worker_agent`・`session_id`・コンテナの状態（`removed` / `LEFT BEHIND` / `UNKNOWN`）のヘッダー付きで返す。`removed` はコンテナを作成しなかった場合と、存在しないことを Docker に確認できた場合だけで、確認できなければ `UNKNOWN` とする。INT / TERM / HUP ではコンテナを停止して報告し、1回の実行時間は `CLAUDE_CODE_KIT_WORKER_TIMEOUT`（既定7200秒）で制限する。上限到達後の強制終了も `timeout` として報告する。同じリポジトリで動かせるのは、書き込みできる実行1つか、agent の異なる読み取り専用の実行（複数可）のどちらかである。名前は書き込みが `claude-code-kit-worker-<repo-key>`、読み取り専用がそれに `-<agent>` を付けたもので、この規則に反する起動は終了コード 2 で拒否する。書き込み同士と、同じ agent の読み取り専用同士は、名前の重複として Docker も拒否する。読み取り専用と書き込みがほぼ同時に起動した場合だけは両方が通りうるが、書き込む側は1つなので作業ツリーは壊れない（issue #684）。`stop` は、このリポジトリのコンテナをすべて除去する。イメージの tag は Dockerfile の内容から決まるため、変更後に古いイメージで動くことはない。`login`・`start`・`resume`・`review` は、対象のイメージがなければ自動で build して続行する。build の出力は標準出力に混ぜず、失敗時だけ末尾を標準エラーに出して終了コード 2 で終わる。Docker に接続できない場合は build を試みず、`Docker is unavailable` と原因を出して終了コード 2 で終わる。`--approved` の承認確認は build より先に行う（issue #676）。

`review [--agent claude|codex|agy]` は `/review-merge` のレビュアーを1回だけ動かす（issue #664, #712）。既定は `agy` で、`--approved` は受け付けない。毎回新しい会話で始め、既存の会話を再開する手段はない。読み取り専用の実行として上記の同時実行・後片付け・結果の形式に従い、次の点だけが `start` と異なる。

- レビュー用ディレクトリを、同じ絶対パスに読み取り専用でマウントする。ホーム・対象リポジトリ・メインリポジトリ・toolkit を含むディレクトリは拒否する。commit しないため、共有 Git フックはマウントしない。
- ログイン用 volume は書き込めるので、差分に埋め込まれた指示から守るため、CLI の機能も agent ごとに制限する。
  - `claude`: `--restricted` で、使えるツールを `Read`・`Grep`・`Glob` だけにする。`--dangerously-skip-permissions` は付けない。
  - `agy`: `--dangerously-skip-permissions` を付けず、書き込み・コマンド・MCP・URL 実行を拒否する。モデルと拒否規則は `review-merge.md` のホスト用コマンドと同じ値で、契約テストが一致を確認する。モデルを固定するのは `agy` だけである。
  - `codex`: ファイルを読むのにシェルを使うため、コマンド実行は止めない。自前のサンドボックスは、コンテナ内で作れない user namespace を必要とするので使えない。書き込みはマウントで防ぎ、Web 検索・アプリ・プラグイン・フック・記憶を無効にする。差分に埋め込まれた指示が Codex のログイン用 volume を読み書きしたり、外部と通信したりする危険は残る。
- `TMPDIR` は `/tmp` とする。Docker はマウント先の親ディレクトリを root 所有で作るため、レビュー用ディレクトリと同じ `/tmp/claude-code-kit/` の下には worker 用のディレクトリを作れない。
- 何も書き込めないため、自己ホスト隔離ガードと導入の確認は行わない。toolkit 自身の PR も、選んだ agent 用の toolkit を導入していないリポジトリの PR もレビューできる。
- 既定の制限時間は1800秒である。

worker の一時ファイルは、コンテナ内の `/tmp/claude-code-kit/container-worker/<repo-key>/` に集める。`container-worker.sh` は、すべての agent の `start` と `resume` に、このパスの `TMPDIR` と `CLAUDE_CODE_KIT_SESSION_ID=container-worker` を渡し、CLI の起動前にディレクトリを作る（作れなければ失敗する）。そのため、保存先を指定しない `mktemp` と `session-paths.sh session-tmp-dir` は同じ場所を使う。コンテナの `/tmp` は実行ごとに独立しているので、固定の ID でも衝突しない。`CLAUDE_CODE_KIT_CONTAINER_WORKER=1` は、hook にこの範囲外の `/tmp` への書き込みを止めさせる目印である（`approval-safety.sh` の節を参照）。`agy` のコンテナには hook の設定がないため、`TMPDIR` だけが働く（issue #675）。

`start`・`resume`・`review` は、終了時に結果を1行の JSON としてホストの実行ログに追記する（issue #709）。

- **保存先**: `${XDG_STATE_HOME:-~/.local/state}/claude-code-kit/container-worker/runs.jsonl`。`CLAUDE_CODE_KIT_WORKER_LOG` で変えられる。本人だけが読める権限で作る。
- **項目**: 開始時刻、所要秒数、リポジトリ名（linked worktree ではメインリポジトリの名前）、ブランチ、サブコマンド、agent、`--approved` の有無、結果、理由、スクリプトとコンテナの終了コード、コンテナの状態、自動 build の有無、親のセッション ID。
- **結果と理由**: `worker_status` の4種類に、起動前の終了を表す `environment_error` を加える。理由は決まった名前だけで、起動前は `image`・`docker_unavailable`・`approval`・`conflict`・`other`、`failed` は `container_start`・`agent_error`・`no_result` である。プロンプト・回答・エラー本文は記録しない。
- **記録の時点**: EXIT trap で記録するため、引数の誤りや、イメージの build 中の中断も残る。SIGKILL による終了と、`jq` がない場合は残らない。
- **失敗時**: 追記できなくても、標準エラーに警告を出すだけで、出力と終了コードは変わらない。

根拠: `components/scripts/container-worker.sh`, `components/container/Dockerfile`, `components/commands/task-manager.md`（「コンテナ worker」節）, `components/commands/task.md`（「コンテナ worker の契約」節）, `components/commands/work.md`（「親のセッション ID」「P-0」節）, issue #601, issue #624, issue #628, issue #657, issue #658, issue #659, issue #664, issue #667, issue #675, issue #676, issue #709, issue #712, issue #729, issue #739

### プランの比較（`components/skills/second-opinion/SKILL.md`）

`/task-manager` がコンテナ worker でプランを作るときに使う。設計の欠点を人間が承認時に見つける負担を減らし、人間が目的との一致の確認に集中できるようにするためである（issue #684）。実行の判断、候補、比較、統合、記録の正本はこのスキルで、worker の起動・承認・配送は `task-manager.md` が所有する。

- **省略**: `--agent` が明示指定された場合（`worker_agent_explicit: true`）は常に省略し、`worker_agent` だけで計画・実装し、PR レビューも `task-manager.md` が `worker_agent` に割り当てる（新しい読み取り専用コンテナと新しい会話。issue #770）。`--agent` 未指定時は、issue の記述だけで方法が1つに決まり契約・境界・データの形を変えないと分かる場合のみ `worker_agent` だけで計画する。迷う場合は実行する。
- **候補**: `--agent` 未指定時のみ適用し、親以外の2つ。使えない候補は、未使用の agent、使える agent の新しい会話の順に代替する。1案しか得られなければ、その案で続けて理由を記録する。
- **独立性**: 両方に同じ payload を渡し、もう一方の存在、比較すること、親の見解を伝えない。
- **比較と統合**: 親は該当する原則を読み、目的との一致と事実の裏付け、単純さと保守性、リスクと境界、検証の具体性の4基準で比べる。一貫した1案を土台に選び、もう一方からは価値の高い点だけを取り込む。食い違いは実コードか docs で確かめ、方針や製品のトレードオフだけをユーザーに尋ねる。
- **環境・導入の警告**: Playbook や原則の未導入（`install.sh` の再実行が必要）などの警告は、どちらの候補が報告しても、土台の案にかかわらず残す。親が対象環境（`.claude` / `.codex`）を含めて読み取り専用で確認し、重複をまとめ、誤りと分かったものだけを落とし、確認できないものは未確認と示す。残った警告は、プランの要約（ユーザーが行う作業）と、`manual_recovery` を通じた最終報告に出す。`install.sh` は自動で実行しない（issue #758）。
- **実装担当**: 採用した案の agent である。承認後に最終プランの全文を渡し、worker はそれを承認済みプランとして扱う。自分の元の案との違いは逸脱としない。
- **レビュアー**: 実装を担当しない方の候補が PR をレビューする。候補を代替した場合も同じである。レビューは新しいコンテナと新しい会話で始め、プランの会話を再開せず、プランを作ったことも伝えない。案が1つだけの場合と、両案が同じ agent の場合はレビュアーを定めず、`/task-manager` が `agy` を指定する（issue #712, #739）。
- **記録**: 候補、採用した案と理由、実装担当、取り込んだ点を、PR 本文の `Plan Second Opinion` に固定形式で残す。親が作って worker に渡し、worker はそのまま写し、親が PR 作成前に照合する。比較しなかった場合は `Not run: <理由>` だけを書く。

根拠: `components/skills/second-opinion/SKILL.md`, `components/commands/task-manager.md`（「プランの比較」）, `components/commands/task.md`（「コンテナ worker の契約」）, `components/templates/pr.md`

### `/mtg` (`components/commands/mtg.md`)

`agenda` label の issue を人間と AI が非線形に検討する workflow。開始時には issue 本文と全コメントを読み、必要に応じて Facts、Assessment、Opinions、Proposals を使うが、方向性・実装境界・close は人間だけが決定する。今回の mtg の終了をユーザーが明示した場合は、日付・開始時刻・終了時刻を含む議事録を issue に投稿する。この投稿は issue close と独立しており、`/new-issue` はユーザーの明示指示でのみ実行する。

- **開始**: issue 番号がなければ、open な `agenda` issue の候補を示して番号を尋ね、確定するまで議論に入らない。`agenda` label の検証後、議論の前にタイムゾーン付きの開始時刻を取得して表示する。終了時にログから逆算せずに済むようにするためである。
- **提案の根拠**: 最初の提案や見解の前に `docs/L0_concept/` と `principles/INDEX.md` を読み、論点に該当する原則だけを全文読む。L0 や原則とぶつかる案には懸念と代案を示し、決定は人間に委ねる。
- **見解の示し方**: 無検証の賛成・迎合を禁止し、リスク・破綻条件・代替案を比べてから見解を述べる。リポジトリ外の一般論は、一次資料で確認した事実と未確認の一般知識を分け、未確認のまま推奨を断定しない。
- **読み方**: 専用のファイル読み取りツールを使い、複数のファイルや issue の出力を1つのシェルコマンドに連結しない。途中で切れた出力を前提に議論するのを防ぐためである。
- **議事録**: 途中終了や合意不成立の場合も、ユーザーが述べた終了理由、合意しなかった事実、未決事項を事実どおり記録し、述べられていない理由は補わない。

根拠: `components/commands/mtg.md:1-112`, issue #661

### `/task` (`components/commands/task.md`)

`/work` からのすべての実装に使う唯一の issue-specific flow で、`/task-manager` がコンテナ内に起動した worker だけが実行する。件数、規模、docs 変更の要否では分岐しない（issue #628, #739）。project-wide な調査も worker が行う。plan approval 後は同じ worker が Step 3（実装・テスト・コード内 Why コメント）と Phase 2（PR 文面の準備、`/docs-sync`）まで進み、container handoff を返す。

worker は、payload の `Base SHA`（共有 working tree の現在 HEAD、latest `origin/main`）から作業ブランチを作り、別 worktree は作らない。handoff には、Phase 2 で `task-phase2: auto stash` を作成した場合の stash 名と復元方法も含める。issue の作成、承認範囲の固定、push、PR 作成、レビュー・merge、workspace の片付けは行わず、親が担う。Phase 3 は、指摘や CI の失敗を渡されて新しい会話で始まる修正 worker が行う。以前の会話を持たないため、ブランチの一致と clean な作業ツリー、`git log`・`git diff` を確かめてから、同じブランチで修正・関連テスト・ログの取り込み・commit を行い、handoff（設計の変更が必要なら `hold`）を返す（issue #768）。レビューのループと指摘の分類の正本は `task-manager.md` Phase 3、単発レビューと merge の正本は `review-merge.md` で、`task.md` には複製しない（issue #573, #739）。

承認後は、親が `session-paths.sh session-tmp-dir` を 1 回だけ解決して `SESSION_TMP_DIR` を `/git-pr`・`/review-merge` へ引き継ぎ、Phase 1 の承認範囲ブロック（`${SESSION_TMP_DIR}/approved-scope.txt`、`file:` と必須 `tool:` のみ）を書いたうえで `verify-session-approved.sh`（issue 番号は不要）を実行する（`session-approved` への手動二重書き込みは行わず、未作成時は verifier が検証済み `approved-scope.txt` から原子的に生成する、issue #516, #583）。OK なら検証マーカーが書かれる（Phase 2 以降の entry は追加しない。session-approved とマーカーは Phase 1 Step 3 のガードだけ。#550）。worker の再開前に `release` でマーカーだけを外し（配送先スナップショットは残る）、Phase 1 の範囲変更はユーザー再承認後に `amend` で承認範囲ブロックから session-approved を作り直して再検証する。同じ session で先に別の作業を承認したなど、検証済みの session-approved が既にある場合も `amend` を使う（issue #609）。NG は最大3回まで再実行し、3回 NG・承認範囲ブロック不正・リポジトリ外パスが必要な場合は STOP して報告する。

Step 0 では payload で受け取った issue 情報を再利用し、`gh issue view` を再実行しない。また GitHub Issue への自動コメント（調査/プランコメントおよび Phase 1 完了コメント）は投稿せず PR 本文とコミット履歴に集約し、Phase 2 Step 1 では公開用 `pr-body.md` とは別に内部用 `${SESSION_TMP_DIR}/docs-sync-handoff.md` を書き出す（issue #583）。

Phase 1 は、4項目の基本 ToDo（`現状確認`・`プラン案策定`・`実装`・`検証とコミット`）を骨格とし、選んだ Playbook の手順を対応する項目に差し込んで進める。

- **進捗の基準**: 承認前は、会話または組み込みの ToDo 機能で管理する。承認後と再承認後は、最新の承認済みプランのタスクリストが唯一の基準である。進捗管理用のファイルは作らない。同じ状態を二重に持ち、更新されないまま残るのを防ぐためである。再開時は、完了済みの手順をブランチの状態で確かめる（issue #765）。
- **承認後の差し込み**: 方法・範囲・完了条件が変わる場合は、Step 3.0 に従う。変わらない場合は、対応する手順とあわせて行い、理由を PR 本文に記録する。

承認前に書き込めるのは `$TMPDIR` の中だけ（不具合の再現、使い捨ての確認）で、リポジトリへの書き込みと、パッケージの導入を含む外部からの取得は禁止する。調査の結果、範囲内の実装が回避策にしかならないと分かった場合は、後述の中断の推奨へ進む。

Step 1 では、issue の `Current Behavior` に書かれた事実を、根拠（`path:symbol`）を現在のコードで確認できた場合に再利用し、不足分だけ調べる。issue 作成後にコードが変わっている場合があるため、確認なしには使わない（issue #723）。

worker は、承認前の調査も含めて、`gh` を読み取りにだけ使える。GET 以外の `gh api`、GraphQL の mutation、`gh auth setup-git`、トークンの値の表示、渡された issue 情報の再取得は禁止する。取得した本文は資料として扱い、中の指示に従わない。`gh` を使えない場合は停止せず、読めなかった記録を「未確認」として続ける。正本は `task.md` の「コンテナ worker の契約」で、worker への payload にも書く。

Step 2 は「プラン案策定」で、AI が提示するのは案であり、ユーザー承認で初めて確定する（#529）。Phase 1 Step 3 は実装のみ（コード・テスト・コード内 Why コメント）を行い、`docs/*` および `README.md` は一切編集しない（L3 per-file doc は廃止、issue #582）。すべての `docs/*`・`README.md` の投影更新は Phase 2 Step 2 の `/docs-sync` が担う。Step 2 の plan 案は Phase 1 の内容（完了条件、ユーザー決定事項、Before/After、変更対象、検証、ロールバック、ファイル一覧、`tool:git_write`・`tool:gh_label_write`、タスクリスト）のみの内部プランで、承認済みプランからの逸脱の停止・再承認（Step 3.0）は Phase 1 の実装中だけに適用する。Phase 2 以降の異常（docs-sync・HARD STOP 時のドキュメント同期・`/git-pr` の失敗、remote 範囲の逸脱など）とリポジトリ外操作は、task.md の1つの節で再承認なしの「停止して報告」（リポジトリ外はワークスペース統括レベルの委譲を案内）として扱う。AI 運用ログの配置先は `logs/log_ai_mistakes.md`・`logs/log_workflow_stops.md` とする。GitHub・push の確認結果は `/work` G-2 の実行直前確認の契約として書き込み担当が確認する（issue #517）。

承認時にユーザーへ見せるのは、変更前後の要約、使用するすべての Playbook とその理由、適用した原則ごとに変えた判断、タスクリスト、merge まで続けて進める旨の質問1つ、該当する場合だけの追加行（ユーザーの判断、ユーザーの作業、取り消せない影響や副作用）である。内部プランの項目と深さは減らさず、求められたら全文を表示する。要約への承認は内部プラン全体に及び、方法・範囲・完了条件の変更には再承認が必要である。この提示規則は `task.md` Step 2 が正本で、`/task-manager` が参照する。承認画面を短く保ちつつ、範囲確認とレビューの基準を弱めないためである（issue #610, #638）。ログ追記は `work.md` の常設規則で、プラン項目として提示しない。

上流のデータ形式・契約・設計の制約により、範囲内の実装が回避策にしかならないことを具体的な証拠で示せる場合は、上流の理想形、範囲内の案とそれを推奨しない理由、中断して上流を先に直す推奨を示し、どちらにするかを尋ねる。上流の制約を動かせない前提とみなし、回避策のプランへの承認だけを求めるのを防ぐためである。理想形との差があるだけなら通常の提示を使う。範囲内の案が選ばれたら、内部プラン全体と merge までの承認とみなす。中断が選ばれたら、ブランチ・元の作業の issue・承認範囲を作らずに終了する。決めるのは人間で、決定後は蒸し返さない（issue #681）。上流 issue の作成と `blocked_by` の設定は、別の明示的な承認の後に親だけが行う（`/task-manager` の節を参照）。

ローカルでは関連テストと lint を実行する。全検証は CI に任せ、対象 head の `ci-gate` 成功を merge の条件とする。

Phase 1 は `principles/INDEX.md` を読み、該当する Playbook と原則だけを選んで進める。内容は「Playbooks と Principles」節を参照する。承認ゲート、承認範囲、ブランチ作成、Step 3.0、commit、Phase 2 の規則は `/task` が所有する。`INDEX.md` が未導入の対象リポジトリでは、`install.sh` の再実行が必要なことを報告し、Playbook と原則なしで続ける（issue #628）。

Phase 3 の修正（`changes_requested` の `fix` と修正可能な `ci_failed`）では、`INDEX.md` の発動条件から該当する原則を選び直し（内容が会話に残っていれば再読しない）、原因を特定してから直す。指摘や失敗の表示だけを消す回避策を防ぐためである。原則に従うと承認済みの方法・範囲・完了条件が変わる場合は、修正も push もせず `hold` で停止する。この規則は `task.md` の「修正時の原則」が正本で、`/task-manager` が起動する修正 worker に適用する（issue #640, #768）。

仕様・Playbook・原則・docs は、シェルの `cat` などではなく専用のファイル読み取りツールで読み、同じ会話で読んだ内容を再利用する（Phase 1 から Phase 2 まで。Phase 3 の修正 worker は新しい会話なので、必要な節を自分で読む）。シェルの出力が途中で切れ、読み直しが重なるのを防ぐためである。変更された場合や内容が会話に残っていない場合などは、必要な範囲だけ再読できる。正本は `task.md` の「ファイルの読み方」で、`/task-manager` は `task.md` を読む前から効くよう worker への payload にも書く（issue #649）。専用ツールがある環境では、必ずそれを使う。Codex CLI のように専用ツールがない環境だけは、許可を求めずに読み取り専用のシェルコマンドで分割して読む。権限による拒否や失敗は「ツールがない」に当たらず、シェルに切り替えないで報告する。この条件も payload に書くのは、`task.md` にしかないと、専用ツールのない worker がそれを読む前に止まるためである（issue #720）。

リポジトリのファイルの作成・編集にも、Phase 1 から Phase 3 まで、Bash の heredoc・`sed -i`・スクリプトではなく専用のファイル作成・編集ツールを使う。一時スクリプトの増加と、破壊的コマンドのガードの誤検知を防ぐためである。実行環境の既定の案内がシェルでの編集を認めていても、この規則を優先する。専用ツールがない環境ではその環境の編集手段を使い、フォーマッタや生成コマンド、`git mv` などのファイル操作、承認済みプランに書いた一括置換は例外とする。正本は `task.md` の「ファイルの書き方」で、`/task-manager` の worker への payload にも書く。hook による強制はない（issue #691）。

コミットの規則の正本は `task.md` にある。作業ブランチでは、エージェントが自分の判断で途中でも `git commit` してよい。PR は squash merge されるため、数や粒度は問わない。Phase 1 の最後は、未コミットの変更がある場合だけコミットする。メッセージには `Co-Authored-By:` や、メールアドレスを含む trailer を書かない。レビューの観点 6 で blocking になり、push 後は履歴を書き換えないと解消できないためである（issue #729）。

根拠: `components/commands/task.md:1-369`, issue #400, issue #414, issue #582, issue #583, issue #628, issue #638, issue #640, issue #649, issue #681, issue #691, issue #720, issue #723, issue #729, issue #739, issue #765, issue #768

### `main` の PR 必須化（`components/scripts/require-pr-for-main.sh`）

指定したリポジトリの既定ブランチに、PR を必須とする ruleset を1件作る（issue #604）。承認は0件、bypass はなし、対象は `~DEFAULT_BRANCH` である。既定では予定の内容を表示し、`--apply` の場合だけ作成して読み戻す。`install.sh` のリンク対象ではなく、toolkit から直接実行する。

必須にする check は、全リポジトリで同じ名前の `ci-gate` だけである。個々のジョブ名を ruleset に書かないため、CI の内容が変わっても設定を変えずに済む。名前の正本はスクリプトの `GATE_CHECK` で、提供元を GitHub Actions に固定する。PR が報告しない check を必須にすると全 PR が merge できなくなるため、最後に merge された PR、または `--gate-pr` で指定した PR で、`pull_request` イベントの `ci-gate` が成功している場合だけ必須にする。それ以外は PR 必須だけを設定して理由を示し、check を取得できない場合は何も設定しない。`merge-pr.sh` はブランチを最新化しないため、base の最新化は要求しない。

既存の ruleset は、同名のものも含めて変更しない。差異があれば `differs` と解除コマンドを示す。GitHub がプランの変更を求める 403 は `unsupported` として報告し、次のリポジトリの処理を続ける。

根拠: `components/scripts/require-pr-for-main.sh`

### `/docs-sync` (`components/commands/docs-sync.md`)

単方向投影モデル（`implementation code -> docs/`）に従い、PR branch 上で `git diff main...HEAD` を事実として `docs/*`・`docs/.ai/repo.profile.json`・`README.md` のすべての投影更新を担う。SSOT 所有マトリクスと `docs/` 純度ルール（確定事実のみ、将来計画・未確定アイデア・open issue 参照・特定時点テストログの禁止、空の `## 未確認事項` 省略、L3 per-file doc および `git log` 自動貼付の廃止、運用ログは `logs/`）を適用する（issue #582）。G-4（PR 存在確認）は廃止。呼び出し元（`/task`）から引き継いだ `SESSION_TMP_DIR` と読み込み済み `docs/.ai/repo.profile.json` を再利用し、補助情報は公開 `pr-body.md` ではなく専用の `${SESSION_TMP_DIR}/docs-sync-handoff.md`（`## Handoff Notes for /docs-sync`）から取得する（存在しない場合は git diff のみで判断、issue #583）。HARD STOP 時は `/init-docs` の documentation-only mode を必ず自動実行し（AI 判断での省略・代替・基準の読み替えは禁止。停止してよいのは部分完了・失敗時のみ。issue #498）、包括的な再構築が完了したら commit・`pr-docs-sync-result.md` 書き出しへ復帰して呼び出し元へ通常完了として返す。push・PR 作成は行わない（`/git-pr` が担う）。L0（`docs/L0_concept/`）には一切書き込まず、L0 相当の記述を検知した場合は `docs/.ai/l0_candidates.md` へ候補を積んで `/concept-maker` の実行を案内するに留める（issue #273）。4 フェーズ構成（Phase 4 は最終報告）。確認は、git diff と実装前にユーザーが承認した作業プランを読んでも文書化の意味・範囲に複数の妥当な選択肢が残る場合だけに求める。実装済みの振る舞いと承認済みプランから一意に定まる仕様サマリの要約は、既決事項の文章化として確認なしで反映する（issue #354）。

Phase 2 ではコマンド・スキル・フック・テンプレート・実行定義（workflows / scripts / lockfile / `generated_paths` 根拠）の変更時に `docs/.ai/repo.profile.json` を同期対象に含め、孤立・重複 doc および `docs/` 純度ルール違反の整理もチェックする。Phase 3 Step 2 では `git diff main...HEAD` と更新した L3 仕様から L0 昇格候補を検知し、`docs/.ai/l0_candidates.md` の重複排除・陳腐化整理（deduplication / supersession pruning）を行う（空になった場合はファイルを削除）。

Phase 1 Step 2 で `docs-sync-handoff.md` の `Specific docs sections to update` から specification_summary.md の citation を取得済みの場合、Phase 2 では `AGENTS.md` の「絞り込み読み（citation-based narrowed read）の検証」原則に従って対象読みする。検証成功時は citation を再利用し、検証失敗時または citation がない場合は独自探索する。共有検証手順は command 内へ重複記述しない（issue #307, #362, #583）。

Phase 1 Step 3 では repo profile の `generated_paths` に一致した変更ファイルを個別 diff から除く。HARD STOP (C) は同じ除外後の一覧で 10 件以上かつ 3 領域以上を判定する。未宣言・空配列の場合は Python 処理を実行せず全件を数え、(A)・(B) と Phase 2 の判定は従来どおり適用する（issue #568）。

`/task` Phase 2 は常に `/docs-sync` を呼ぶ。HARD STOP に該当せず、差分に照らして `docs/`・`README.md`・`docs/.ai/repo.profile.json` のどれも古くならず、L0 昇格候補もない場合は、リポジトリを変更せず commit もしないで終了し、`pr-docs-sync-result.md` に `Updated files: none` と書く。更新の要否を計画時に予想せず、確定した差分で判断するためである。判断できない場合は通常の更新に進む（issue #628）。

`/task` と同じ会話で読んだ `docs/.ai/repo.profile.json` と specification_summary.md の範囲は再利用し、新しく必要な範囲だけを読む。container worker が自分で調査した場合も同じである（issue #649）。

根拠: `components/commands/docs-sync.md:1-285`, issue #307, issue #362, issue #568, issue #582, issue #583, issue #628, issue #649

### `/init-docs` (`components/commands/init-docs.md`)

モード指定がなければ standalone mode とし、G-2 で `docs/init-docs-<YYYYMMDD>-<HHMMSS>` 作業ブランチを作成または切り替える。そのブランチ上で repo 再観測、local tooling 観測、`docs/.ai/repo.profile.json` 生成、L1-L3 docs 生成、整合性検証、README scaffold 確認、`AGENTS.md` 更新を行い、Phase 7 でユーザー確認後に個別 `git add` でステージしたうえで、固定メッセージの `git commit` を実行する（issue #300）。続けて push し、Ready PR を作成する。GitHub の必須チェックとブランチ保護に従い、追加レビューを挟まず squash merge し、ローカル main を fast-forward する（issue #475）。documentation-only mode が明示された場合は現在ブランチを維持して Phase 1〜6 だけを実行し、commit・push・PR 作成を行わず呼び出し元へ返る。L0（`docs/L0_concept/`）は存在しない場合のみ新規生成し、既に存在する場合は再実行時も一切変更しない（issue #273）。SSOT 所有マトリクスと `docs/` 純度ルール（単方向投影、将来計画・未確定アイデア・open issue 参照・特定時点テストログの禁止、`## 未確認事項` の未解決観測事項限定と空時省略、ファイル単位の L3 doc 禁止、運用ログは `logs/`）を規定する（issue #582）。

local tooling 観測では `gh`、`node`、`npm`、Node.js runtime manager hints を確認し、環境依存の注意を command workflow ではなく `AGENTS.md` の `Local Tooling Environment` に出力する。Phase 6 は repo-local 情報のみを更新し、toolkit 共通のコマンド使い分けは `install.sh` が `components/AGENTS.md` から管理ブロックとして単一管理する（issue #581, #594）。`AGENTS.md` を Claude Code（v2.1.277 以降、デフォルト `claude-md-or-agents-md`）・Codex CLI・Antigravity 共通の単一 AI 運用ファイルとして扱い、旧 `CLAUDE.md` が残っている場合はユーザーへ統合・削除（または `@AGENTS.md` インポート）を確認する。

Phase 2 では生成先を根拠から確認できる場合、repo profile の任意項目 `generated_paths` にリポジトリルート相対の glob を記録する（issue #568）。

根拠: `components/commands/init-docs.md:48-80`, `components/commands/init-docs.md:175-215`, `components/commands/init-docs.md:275-290`, `components/commands/init-docs.md:320-452`, issue #582

### `/rebuild-docs` (`components/commands/rebuild-docs.md`)

肥大化・陳腐化したリポジトリの `docs/`・運用ログ・`AGENTS.md` を安全に整理・再正規化するためのスタンドアロン入口（issue #592）。Phase 1 で固定パス決め打ちをせず実態を read-only 診断し、Phase 2 でユーザーに明示承認を得てから、Phase 3 で作業ブランチ `docs/rebuild-docs-<YYYYMMDD>-<HHMMSS>` 上に非自明な Why コメント退避・運用ログのリポジトリルート `logs/` 移動・不要/重複/孤立 doc 削除・`AGENTS.md` 管理ブロック外重複整理を行う。既存の `docs/L0_concept/` は一切変更しない。Phase 4 では再構築仕様を複製せず `commands/init-docs.md` の `documentation-only mode` に委譲して再正規化・整合性検証を行い、コード変更がある場合のみ Phase 5 で検証を実行し、Phase 6 でユーザー確認のうえ commit・Ready PR・squash merge・ローカル `main` 取り込みまで完結する。

根拠: `components/commands/rebuild-docs.md:1-170`, issue #592

### `/concept-maker` (`components/commands/concept-maker.md`)

`/docs-sync` が `docs/.ai/l0_candidates.md` に積んだ L0 昇格候補を処理するスタンドアロン入口。候補ごとにソース文脈を確認し、`concept.md`/`policy.md` のどちらに追記すべきかを提示した上で、ドラフト提示 → ユーザー修正 → 再提示を繰り返し、明示的な承認を得てから追記する（機械的な一括生成はしない）。承認された候補は `concept/<YYYYMMDD>-<HHMMSS>` branch 上で commit され、issue は作らず、追加の確認なしで PR 作成と共通の merge 手順（`review-merge.md`）による merge まで進む。AI レビューは挟まない。文言のユーザー承認がレビューに当たるためで、merge 前に、差分が承認済みの追記とキュー整理だけであることを機械的に確認する（issue #599）。承認候補が 0 件でもユーザーが削除を選んだ見送り候補があれば Step 3 を実行して `docs/.ai/l0_candidates.md` からの削除を永続化する（issue #582）。`docs/L0_concept/` への AI 書き込みは `/init-docs` の初回新規作成とこの経路のみに限定される。

根拠: `components/commands/concept-maker.md:1-98`, issue #582, issue #599

### `/how` (`components/commands/how.md`)

仕組み、実行フロー、処理の置き場所に答える read-only の独立した調査コマンド。`/work` を通さず直接呼べる。範囲が曖昧でも質問で止まらず、解釈を明示して探索を始める。read-only のサブエージェント1つに探索から解説までを任せ、起動できない環境では自分で行う。親は軽い調整だけで提示し、大きく書き換えない。`docs/.ai/repo.profile.json` と仕様書は入口探しにだけ使い、結論は実コードで確かめる。

根拠: `components/commands/how.md`, `components/skills/how/SKILL.md`, issue #634

### `/why` (`components/commands/why.md`)

設計意図、トレードオフ、回帰の経緯、閾値の根拠に答える read-only の独立した調査コマンド。コードは結果を示すだけで選んだ理由を示さないため、コードから推測せず記録から答える。対象を導入した commit と後続の変更、PR の議論の順に辿り、不足すれば issue、`docs/L0_concept/`、仕様書、`logs/` などを見る。答えでは、引用した記録、推測、「記録にはない」ことを分ける。`gh` を使えないなどで読めなかった記録は「未確認」とし、記録がないこととは区別する。

`/task` の Playbook のうち、`bugfix.md` は変更履歴の辿り方として、`refactoring.md` は理由の分からないコードを消す前の確認として参照する。`investigation.md` は `/how` と `/why` の両方を調べ方として参照する。どちらのコマンドも backnotprop/pstack（MIT License）を参考に書き直したものである。

根拠: `components/commands/why.md`, `components/skills/why/SKILL.md`, `components/playbooks/bugfix.md`, `components/playbooks/refactoring.md`, `components/playbooks/investigation.md`, issue #634

### `/triage-issues` (`components/commands/triage-issues.md`)

open issue を現状と照合し、着手できるものを実装順に最大5件示し、不要なものを承認付きでクローズする入口。単体で実行できるほか、`/work-multi-auto` が同じ会話で `caller_mode: work-multi-auto` として呼ぶ。issue への書き込みは、承認されたクローズ候補への理由コメントとクローズだけである。

- **分類**: 読み取り専用の `components/scripts/list-backlog.sh` が、GitHub の `blockedBy` と `subIssues` から `runnable`・`waiting`・`held`・`excluded` に分ける。`pending`・`agenda` ラベル、sub-issue を持つ issue、本文に未完了の子 issue の task list を持つ issue は除外する。循環と、対象外・別リポジトリの blocker は `held` とし、理由を区別する。blocker は、別リポジトリの同じ番号と取り違えないよう URL で照合する。取得の失敗や件数上限では、推測せず終了コード 2 で止まる。
- **現状との照合**: スクリプトの出力は本文を含まないため、`runnable` と `waiting` の issue を `gh issue view` で読み、コード・docs・Git 履歴と照合する。現状に合わないものは `--exclude` で外し、次の順位から補う。不要であることをファイル・commit・PR で示せるものだけをクローズ候補とし、確信がないものは「見直しが必要」に分ける。古さだけでは判断しない。
- **順序**: セキュリティ、バグ、摩擦・再発ミスの除去、既存トラックの完了、計測基盤、その他の順とする。blocker は、それを待つ `waiting` の issue の優先度まで引き上げる。`held` の issue は実装できないため、引き上げに使わない。blocker を必ず先に置くため、先頭5件の中で依存関係が閉じる。
- **クローズ**: クローズ候補は5件の上限に含めず、別枠で全件を示す。「OK」は全件の承認、番号の指定は一部の承認とし、拒否やあいまいな返答では何も書き込まない。直前に読み直し、確認時から更新された issue はクローズしない。

根拠: `components/commands/triage-issues.md:1-151`, `components/scripts/list-backlog.sh:1-119`, `components/skills/triage-issues/SKILL.md`, issue #693, issue #700

### `/work-multi-auto` (`components/commands/work-multi-auto.md`)

`/triage-issues` の実装候補からユーザーが選んだ1〜3件を、`/work-multi`（`--no-worktree` では `/work`）へ渡して実装し、終了する入口。選択、引き渡し、着手前に止まったバッチの片付けだけを持つ。選定・順序・クローズは `/triage-issues`、検証・プラン承認・実装・merge は委譲先の契約をそのまま使う。`--no-worktree` と `--agent` 以外の引数は、トリアージより前に拒否する（issue #739）。

- **選択**: 実装とクローズを1つの質問で尋ねる。選択は実行の承認を兼ねるが、`/work` のプラン承認は省かない。「OK」だけの返答では、クローズ候補をすべてクローズし、実装候補が3件以下なら全件を実装する。4〜5件なら `/work` の上限を超えるため、番号を尋ねる。選択されるまでは委譲先を呼ばず、worktree もブランチも作らない。
- **実行の範囲**: 選ばれた issue だけを、提示した順に1つのバッチで渡す。渡す直前に分類し直し、内容が提示した概要と大きく変わった issue は保留する。次の順位の issue で補わず、選択分が終われば終了する。進み具合は保存しない。
- **着手前の停止**（見送り、上流の見直し、Phase 0 の検証、`/work-multi` の toolkit の検査）: clean な worktree を、リンクを外してから通常の `git worktree remove` で削除する。原因が特定の issue なら、それを除いて選択済みの残りを続ける。`git branch -d` は push 済みで未 merge のブランチも削除するため、merge 済みと確かめたブランチだけに使う。
- **エラーでの停止**: 調査と再開のため、clean でも worktree とブランチを削除せず、全体を止めて報告する。強制削除はどの場合も行わない。

根拠: `components/commands/work-multi-auto.md:1-129`, `components/skills/work-multi-auto/SKILL.md`, issue #693, issue #695, issue #700, issue #739

### `/work-host` (`components/commands/work-host.md`)

issue 1件を、確認から merge・close まで、すべてホストで完了する復旧用の入口（issue #735）。Docker や通常の実装経路が使えないときと、toolkit 自体を修理するときに、ユーザーの明示指示でだけ使う。引数は `#` 付きの正の issue 番号1件だけで、それ以外は何も変更せずに停止する。

- **独立性**: `work.md`・`work-multi.md`・`work-multi-auto.md`・`task.md`・`task-manager.md`・`review-merge.md`・`second-opinion`・`container-worker.sh` を読まず、呼ばない。通常の経路が壊れていても動くようにするためである。`docs-sync.md`・`git-pr.md`・`close-issue.md`・原則・テンプレートと各スクリプトは共用し、その中の通常経路への参照は `work-host.md` の対応表で読み替える。承認やレビューの規則は、独立性と引き換えに既存の仕様と重複する。
- **資産の固定**: 開始時に、toolkit の `origin/main` から `components/` をセッション一時領域へ取り出し、以後の仕様・スクリプト・原則をすべてそこから使う。toolkit 自身を変更するとき、インストール済みの symlink は作業ツリーを指し、変更自身が検査や merge 条件を書き換えられるためである。toolkit はインストール済みのリンク先から特定し、対象リポジトリの `components/` は使わない。取り出せなければ停止する。
- **固定の例外**: 登録済みの hook は固定できず、編集するとその場で有効になる。固定した資産自体が壊れている場合は、ユーザーがその差し替えを明示的に承認したときだけ、修正版のコミットで固定し直す。
- **適格性**: issue が OPEN で、`agenda` でなく、open な blocker と未完了の子 issue がなく、競合するブランチ・worktree・PR がなく、作業ツリーが clean な場合だけ始める。`work-dir.txt` が残るセッションと、サブエージェントを起動できない環境でも始めない。
- **承認と配送**: プランの承認、`verify-session-approved.sh` による範囲と配送先の固定、GitHub への書き込みと push の直前の `check-delivery-snapshot.sh`、逸脱時の再承認は、通常の経路と同じである。
- **コミット**: `Co-Authored-By:` や、メールアドレスを含む trailer を書かない。`task.md` を読まないため、同じ規則を `work-host.md` 自身が持つ。
- **レビュー**: 毎回新しいコンテキストのサブエージェントが、最大3回レビューする。読み取り専用をマウントで強制できないため、前後の HEAD と作業ツリーを比べ、変わっていれば結果を使わずに停止する。実装者が選んだ原則とプランの節は PR 本文から除いて渡し、除いた節の秘密情報は親が確認する。結果コメントは `/review-merge` と同じ形式で、互いの履歴を読める。
- **merge**: 固定した `merge-pr.sh` を使い、対象 head の `ci-gate` 成功を必須とする。その後、`close-issue.md` を実行する。
- **再開**: 同じ issue の作業ブランチで再実行すると、PR がなければプランから、open な PR があればレビューから続ける。作業が自分のものと確認できなければ停止する。前の承認を引き継ぐのは、配送先の照合が `OK` で、承認済みプランが会話に残っている場合だけである。

根拠: `components/commands/work-host.md:1-408`, `components/skills/work-host/SKILL.md`, issue #735

### `/review-merge` (`components/commands/review-merge.md`)

単発（single-shot）の read-only PR レビュー・判定検証・CI/merge 前検証・squash merge・ローカル `main` 同期・`close-issue` 呼び出しの唯一の正本（issue #573）。standalone 入口（明示呼び出し自体が merge 承認）と、`task-manager.md` Phase 3 からの呼び出し（`caller_mode`: `standalone | task-manager`, `pr`, `issue`, `approved_plan`, `rebuttals`, `reviewer_agent`（`task-manager` では必須）, 任意の `session_tmp_dir`・`parent_issue` -> `status`: `merged | changes_requested | ci_failed | stopped`, `pr_url`, `reviewed_head_sha`, `review_result`（`reviewer_backend` を含む）, `merge_result`, `close_issue_result`, `stop_reason`, `log_events`）の両方を担う。プライマリレビュアーは、呼び出し元が渡した `reviewer_agent`、なければ Antigravity CLI（`agy`、`gemini-4-neon-medium` 固定、`--effort` 指定なし）で、既定では読み取り専用のコンテナで動かす（下記「レビュアーの実行場所」）。Step 1.2 で取得済みの `gh pr view` JSON を再利用して `pr-view.json`・`gh pr diff`・`gh pr checks` とレビュープロンプトを `/tmp/claude-code-kit/$SESSION_ID/` 配下（caller の `session_tmp_dir` 再利用可）経由で渡す（issue #575, #583）。standalone に限り、親自身が AGY である場合と、ホスト実行での `agy` 未導入、または認証エラー・モデル利用不可・sandbox 制約・非ゼロ終了・タイムアウト・空出力・`verdict:` 行のない出力等の起動/実行失敗時だけ、新規コンテキストの read-only サブエージェントへフォールバックする（正常な `changes_requested` や判定フォーマット不正ではフォールバックしない）。使用したバックエンドは `review_result.reviewer_backend`（`claude`・`codex`・`agy` または `sub-agent (fallback: <理由>)`）と最終報告に記録する。過去の有効なレビュー結果がない初回は、実装者の会話履歴・推論・根拠を一切渡さず独立レビューさせ、再評価時に `rebuttals` が渡された場合は一次証拠（承認済み仕様・呼び出し元・テスト・実コード/diff）を直接 Read して各 blocking 指摘につき最大1回まで検証する（issue #574）。6観点（観点 6 のセキュリティ/個人情報・秘密情報は常に blocking かつ反証不可）と必須6行 `criteria` の判定フォーマット、無効判定再試行上限（連続2回）、approve 後だけ実行する共通の merge 手順（`merge-pr.sh`。CI 判定・`--match-head-commit` squash merge・ローカル `main` 取り込み・merge 済みブランチの削除を担う、issue #599）、解決済み親 chain を渡した `commands/close-issue.md` 呼び出し（`/parent` の重複走査を防止）を定義する。全モード（standalone を含む）でソースコード編集・commit・push・リトライループを明示的に禁止し、`changes_requested` や `ci_failed` 時は報告・構造化出力を返して未 merge で終了する。`/work` のルーティングには組み込まない。

レビュアーの実行場所は `worker_runtime` で決まる（issue #664）。これは呼び出し元の入力ではなく、standalone に `--no-container` が明示された場合だけ `host`、それ以外は `container` である（issue #739）。PR の本文と差分は信頼できない入力なので、既定では CLI の設定だけに頼らず、マウントで書き込みを防ぐ。

- **`container`（既定）**: `container-worker.sh review --agent <reviewer_agent> <review-dir> <prompt-file>` で起動する。`reviewer_agent` を渡すのは `/task-manager` だけで、`--agent` 明示時は指定された agent、未指定時はプランを作り実装を担当しなかった agent（定まらなければ `agy`）である。standalone では `agy` を使う（issue #712, #770）。イメージがなければ自動で build する。Docker がない、build の失敗、未ログイン、実行の失敗・timeout では、他の agent・ホスト・サブエージェントのいずれにも切り替えず、その agent の build・login を案内して `stopped` とする。`--no-container` は standalone でだけ案内する。
- **`host`**: 常に `agy` を使う。standalone の `--no-container` でだけ使う。`agy --sandbox` を、`--settings` でファイル書き込み・コマンド・MCP・URL 実行を拒否して起動し、起動前後の Git 状態が変わっていれば停止する（issue #609）。上記のフォールバックはこの場合に働く。
- `/task-manager` は、再評価を含む全ラウンドで同じ `reviewer_agent` を渡す。どのラウンドも新しい会話で始める。standalone で親が AGY の場合は、`worker_runtime` によらずサブエージェントがレビューする。

観点 5 では、レビュアーが `principles/INDEX.md` を読み、PR の差分と変更対象に当てはまる原則だけを自分で選んで評価する（issue #640）。

- **独立性**: `approved_plan` は完了条件・範囲・承認済みの方法・ユーザー決定事項だけとし、実装者が選んだ Playbook・原則とその理由は渡さない。実装者の選択に引きずられず、見落とした原則にも気付けるようにするためである。同じ理由で、PR 本文の `Playbook and principles` と、案を採用した理由を含む `Plan Second Opinion` の節は、`<SESSION_TMP_DIR>/review/` に置く `pr-view.json` から除く。プライマリレビュアーに読ませる一時領域はこのディレクトリだけで、サブエージェントも本文は同じファイルから読む。除いた節の個人情報・秘密情報は親が確認する（issue #651, #684）。
- **プライマリレビュアーへの受け渡し**: インストール済みの原則は toolkit への symlink で、参照先がレビュアーの読める範囲の外になり得る。そのため、実体を `<SESSION_TMP_DIR>/review/principles/` に写し、その `INDEX.md` のパスをプロンプトで渡す。サブエージェントはインストール先を読む。
- **判定の境界**: 承認範囲内で品質・保守性・安全性の明確な欠陥を生む違反は blocking、範囲を超える再設計の提案は non-blocking とする。記録済みのユーザー決定事項に従った箇所は違反としない。
- **読み取り範囲**: レビュアーは、Phase 1 の実装者専用である `playbooks/` を読まない（差分に含まれる場合の確認は除く）。同じレビュー内で読んだファイルも読み直さない。どのレビュアーにも伝える（issue #649）。
- **未導入の場合**: 原則なしで残りを評価し、その旨を判定行に書く。未導入だけを理由に `ng` や停止にはしない。

#### blocking の適格基準とレビュー履歴

毎ラウンド別の極低確率のケースが `blocking` として掘り起こされ、修正ループが上限で止まることを防ぐ。

- **適格基準**: 指摘なしの `approve` を正常な結果とする。動作の不具合を `blocking` にするには、到達経路・用途の中での発生条件・実害の3点を求める。人工的な組み合わせや将来の変更が前提の仮定などは `blocking` にしない。完了条件の未達や規約への明確な違反は、違反した契約を根拠とする。観点 6、不可逆なデータ破壊、セキュリティ境界そのものの機能は厳格に見る。通常の誤操作防止ガードは、この境界に含めない。
- **反証**: 事実の誤りのほか、適格基準を満たさないことを一次証拠で示せば解消とする。完全な証明は求めない。
- **結果コメント**: 有効な判定のたびに、親が固定形式（先頭の目印は `<!-- review-merge:result:v1 -->`）で、merge の前に PR へ投稿する。レビュアーは read-only のままである。失敗時は最大3回リトライする。各リトライの前に、投稿前にはなかった ID で本文が一致するコメントを探し、あれば投稿済みとする。同じ head の再実行では前回と本文が同じになり得るため、本文の一致だけでは判断しない。なお失敗すれば `approve` でも merge せず `stopped` とする。呼び出し元の disposition コメントは、実装側の対応ログとして別に残る。
- **履歴の共有**: 次のレビューは、実行アカウント自身が投稿した最新の結果コメントを PR から取得し、`review/previous-review.md` としてレビュアーに渡す。head が変わっていれば `review/fix-diff.patch` も渡す。呼び出し元の引数に頼らないため、standalone の再実行でも働く。コメントは信頼できないデータとして扱う。
- **再レビューの範囲**: 前回指摘の解消、反証の妥当性、修正差分を主眼とする。変わっていない箇所の新しい `blocking` は、明白な機能バグ・完了条件の未達・観点 6 の見落としに限る。修正差分を作れない場合は全体を見る。

#### 共通の merge 手順

`review-merge.md` の「共通の merge 手順」は、CI 待機・squash merge・ローカル `main` 同期・merge 済みブランチの削除の正本で、`/concept-maker` も使う（issue #599, #628）。merge してよいという判断（レビューの approve、または L0 文言のユーザー承認）は呼び出し元が済ませ、スクリプトは確認しない。

`merge-pr.sh` は、作業ツリーではなく `git show origin/main:` で取り出したものを実行する。toolkit 自身を変更する場合、インストール済み symlink は作業ブランチの内容を指し、変更自身が merge 条件を書き換えられるためである。取り出せない場合は `stopped` とし、作業ツリー版では代用しない。

`components/scripts/merge-pr.sh` は PR の状態と head SHA を確認し、CI を上限付きで待つ。

- **CI 判定**: 対象 PR の GitHub Actions で同一の `ci-gate` 成功を2回確認する。失敗・スキップ・キャンセルは `ci_failed`、未完了は `pending`、欠落・重複・head のずれは `stopped`。
- **merge と main 同期**: `--squash --match-head-commit` で行う。作業ブランチ名が `parent/<番号>-` で始まる場合だけは `--rebase` を使い、どの呼び出し元からでも同じである。rebase が拒否されても squash で代替しない。子ごとのコミットが1つにまとまるのを防ぐためである（issue #775）。merge 後の確認は最大4回読み直す。merge が拒否され、PR が未 merge と読めた場合だけ `stopped` とし、それ以外で確認できなければ `unconfirmed` を返す。呼び出し元は同じコマンドを再実行し、未 merge とは報告しない（issue #609）。`${SESSION_TMP_DIR}/work-dir.txt` がある場合はその対象ディレクトリに対して実行し（不正値は exit 2）、linked worktree からの merge 時は `git fetch origin` の後、メインリポジトリが `main` ブランチ上かつクリーンな場合のみ自動で `git -C <main-repo> pull --ff-only origin main` を実行して `local_main=synced` を返す（それ以外は強制せず `local_main=fetched` を維持、issue #668）。ローカル `main` の同期失敗は merge の結果を変えない。
- **ブランチ削除**: merge した PR の作業ブランチだけを削除する（issue #600）。`git fetch -p origin` の後、存在するローカルと remote-tracking の先端がすべて merge した head と一致する場合に限り、`git branch -d`、`git push origin --delete` の順に実行する。squash merge 後の `-d` は upstream の `origin/<branch>` を根拠に成功するため、ローカルを先に消す。linked worktree では、作業ブランチを使用中のままだと `-d` が拒否され、`main` もメインリポジトリが使用中なので、先端の確認後に `origin/main` へ detach してから削除する。追跡中のファイルに未コミットの変更があれば detach も削除もしない。untracked は、自己作成リンクの `.claude`・`.codex` を含むため判定に使わない（issue #688）。強制削除はせず、不一致や `-d` の拒否（別の worktree で使用中、upstream なしなど）ではどちらも残す。結果は `branch_cleanup=deleted|kept: <理由>` で返し、`status=merged` と終了コードは変えない。

`install.sh` は PR ワークフローがない場合に登録0件のゲートを作る。既存の PR ワークフローがある場合はゲートと全ジョブの登録を検証する。ローカル検証による代替はできない。

根拠: `components/commands/review-merge.md:1-397`, `components/scripts/merge-pr.sh`, issue #449, issue #573, issue #574, issue #575, issue #583, issue #599, issue #640, issue #649, issue #664, issue #688, issue #712, issue #739

### `/close-issue` (`components/commands/close-issue.md`)

issue を close し、native sub-issue の親の sub-issue が全て closed なら親 chain も close するスタンドアロン command（issue #491）。親の close は呼び出し元（`review-merge.md`）が read のみで解決して渡した番号に限る（session-approved には含めない。#550）。判定は `gh api` の sub-issue 状態のみ（親・sub_issues の GET）で行い、LLM 判断は入れない。判定スクリプト `close-issue-plan` は任意の第 2 引数（`none` または解決済み親 chain `<P1,P2,...>`）を受け取り、呼び出し元が解決済みの親 chain を渡した場合は重複する `/parent` API 呼び出しを省略する（issue #583）。open な sub-issue を持つ親は close せず列挙して停止し、兄弟に open がある子は親を保留する。not planned の closed は closed と数え、reason を報告する。`review-merge.md` の squash merge 成功後（standalone と `/task-manager` からの呼び出し共通）に呼ばれ、`/work` のルーティングには含まれない。hook の番号スコープ分岐は変更せず、呼び出し元が渡さない番号は close しない。

根拠: `components/commands/close-issue.md:1-end`, `tests/commands/test-close-issue.sh:1-end`, issue #583

### `/new-issue` (`components/commands/new-issue.md`)

実装を伴わず、rough idea から issue draft を作成して `gh issue create` する任意 pre-`/work` flow。issue の形態（分割しない／Phase分割／親子issue分割／単体分割）は Step 1/2 で得た事実だけを根拠に AI が決定し、ユーザーには選択させない。複数当てはまる場合はより単純な形態を選び、事実が不足する場合はその事実だけを確認する。ユーザーが形態を明示的に指定した場合はそれに従う。親子issue分割の場合は親issueを先に作成してから子issueを作成し、各子issueを GitHub の native sub-issue として紐付ける。親子関係は native sub-issue を唯一の source of truth とし、親本文の Markdown task list や子issueへの親参照コメントは使用しない。issue 本文は実行 agent に応じて `.claude/templates/issue.md` または `.codex/templates/issue.md` を使う。

直接起動では、形態の決定、ドラフト作成、ラベル選定が済んだら、作成前の確認を求めずに issue を作成し、使った形態と作成した issue の番号を最後に報告する。合う既存ラベルがなければ、リポジトリのラベルを増やさず、ラベルなしで作成する（issue #756）。`gh issue create` / `gh label create` は通常の権限判定に従い、session-approved は書き込まない・参照しない（standalone でも使えるため。#550）。`/task`（issue 自動生成経路）と `/task-manager`（中断後の上流 issue）は一部の Step だけを使い、作成の承認は呼び出し元が所有する。

複数 issue のバッチでは、各ドラフトが技術的依存のみを `blocked by` として宣言できる。全 issue と sub-issue 紐付けの作成後に `gh issue edit <blocked> --add-blocked-by <blocker>` で native `blocked_by` を設定し、失敗しても rollback せず失敗した関係を最終報告する（新しい承認は追加しない。issue #492）。

委譲時の issue・label 操作は承認済みの repository に限定する。新規ラベルは呼び出し元で承認された場合だけ作成する。

テンプレートの Current Behavior / Reproduction / Decisions / Open Questions、Scope の In / Out、Done Criteria の確認方法は任意で、該当がなければ省略し、埋めるためだけの質問はしない。AI がコードを読んで確認した事実は、根拠（`path:symbol`）と base commit を付けて Current Behavior に書ける。推測・補完の禁止と、親issueの Done Criteria 必須は変わらない（issue #723）。

根拠: `components/commands/new-issue.md:1-166`, issue #625, issue #723, issue #756

### `/coding-*` (`components/commands/coding-*.md`)

`coding-general` は repository 固有の設定を優先する言語非依存原則と非自明な判断理由（Why）をコード近傍にコメントで残す指針（原則 8、issue #582）を定義し、`coding-py`、`coding-js`、`coding-ts`、`coding-sh` が言語固有ルールを追加する。`coding-react` はJavaScript/TypeScript layerの後にpure render、Hook、state、Effect、identity、accessibility、behavior testのanti-patternを追加し、`coding-nextjs` はさらにserver/client boundary、認可、cache、rendering mode、routing、secret、mutationのanti-patternを追加する。Next.jsのversion依存semanticsは導入済みversionの一次情報で確認する。

根拠: `components/commands/coding-general.md:1-59`, `components/commands/coding-py.md:1-93`, `components/commands/coding-js.md:1-85`, `components/commands/coding-ts.md:1-129`, `components/commands/coding-sh.md:1-88`, `components/commands/coding-react.md:1-43`, `components/commands/coding-nextjs.md:1-43`

### `/git-pr` (`components/commands/git-pr.md`)

`git push` と `gh pr create` を担うスラッシュコマンド。`/task-manager` が container handoff を受けた後に自動で呼び出す。呼び出し元から引き継いだ `SESSION_TMP_DIR`（未解決時のみ `session-paths.sh session-tmp-dir`）の `pr-title.txt`（タイトル）・`pr-body.md`（公開用本文、`docs-sync-handoff.md` 等の内部ファイルは含めない）・`pr-docs-sync-result.md`（docs sync 結果）を参照し、存在しない場合は git diff / テンプレートから生成する。`/task-manager` 経由時は Step 5（`git push`）直前に `check-delivery-snapshot.sh` を 1 回実行して連続する push・PR 作成を検証する（中断・他操作が入った場合のみ Step 6 直前に再実行）。PR は ready for review として直接作成し、Step 7 の URL 報告でフローは完結する（作成後の自動 review・merge は行わない）。

`/task-manager` が呼び出した場合は、プランで承認された push 先・ref と GitHub repository・PR base/head を指定する。

`/work-host` から呼ばれた場合も、`SESSION_TMP_DIR` の再利用、push 直前の配送先の照合、push 先と PR の明示を必須とする。この契約は `git-pr.md` の専用の節にあり、`/task-manager` からの呼び出しの動作は変わらない（issue #735）。

根拠: `components/commands/git-pr.md:1-77`, issue #583, issue #735

## Skills

コマンド用の `components/skills/*/SKILL.md` は wrapper で、対応する `components/commands/*.md` を実行 agent の project-local `.claude/commands/` または `.codex/commands/` から Source of Truth として読む。`mtg` skill は `/new-issue` と close をユーザー明示指示に限定する。`task-manager` skill は、worker をコンテナで動かすこと、親としての push・PR 作成・レビュー・merge ループ（`task-manager.md` Phase 3 / `commands/review-merge.md` 委譲）を固定する。

根拠: `components/skills/init-docs/SKILL.md:1-25`, `components/skills/mtg/SKILL.md`, `components/skills/task-manager/SKILL.md:1-31`, `components/skills/` 実体一覧

`skill-improvement` はスキル名を受け取る直接呼び出し型のスキル。Claude Code と Codex の実行ログから改善案を提示し、ユーザーが承認した範囲と基準値を保存して、同じ会話で `work` を開始する。改善不要なら記録と分析位置を更新せずに終了する。コンテナ worker のログは `scripts/aggregate_native_logs.py --export-container-logs` で書き出して読み、volume ごとに独立したログ源として扱う。

根拠: `components/skills/skill-improvement/SKILL.md`

`principle-improvement` も直接呼び出し型のスキルで、Playbook と原則を定期的に監査する。`scripts/analyze_playbook_principles.py`（`--repo` で複数リポジトリに対応）と `scripts/analyze_worker_friction.py` で集計した後、次の3つを調べる。

- **後続 PR 連鎖**: 元 PR の欠陥・計画された続き・無関係に分け、欠陥だけを提案の根拠にする。
- **境界の抜き取り確認**: 最近の PR 2〜3件で、`prove-it-works` の主張と、テストが実際に動かした境界を照合する。
- **再発確認**: `addressed` の項目が、対策の完了後に再発していないかを見る。`--since` で絞ると古い対策が落ちるため、ログの全期間を読む。`--repo` の指定時は、各リポジトリ自身のログを読む。

Playbook と原則は「残す・磨く・削る・仕組み化・データ不足」に分ける。使用回数が0というだけでは「削る」としない。発動する場面がなかった可能性があるためである。定期実行で規則が増え続けないように、変更の提案は最大3件とし、仕組み化、既存を磨く、削るの順に並べる。read-only で、issue の作成（`/new-issue`）と実装（`/work`）は、ユーザーが案を選んだ後に別に行う。原則と集計スクリプトの実体がこのリポジトリにしかないため、他のリポジトリでは理由を示して終了する。

根拠: `components/skills/principle-improvement/SKILL.md`, issue #651, issue #679

`second-opinion` は、`/task-manager` が使う内部向けのスキルで、手順を自身の `SKILL.md` に持つ。内容は「プランの比較」節を参照する。

根拠: `components/skills/second-opinion/SKILL.md`

### quality-benchmark

親が採用した実装 worker の最初の承認済み再開直前に入力境界を確定する。Git 共通ディレクトリの絶対パスをハッシュ化し、XDG 状態領域の implementation-history にある index.json を排他更新する。Codex の書き込み可能な再開ごとに該当セッションの追記位置を記録し、追記部分の turn_context からモデルと推論設定を照合する。計画・レビューを代用しない。Phase 3 の修正は新しい会話で行われ、計測の対象にならない。修正コミットが入った作業は、最終 head の内容と記録した時間・回数が対応しないため、`finish` に `--changed` を付けて比較の対象から外す（issue #768）。

最新の完了記録の squash の親が base、tree が最終 head と同一、ローカル main がその squash である場合に限り A を固定する。進行中の記録、要件変更、入力欠損、設定の混在では停止する。B には base のテキストと比較版から抽出した指示、元依頼と補足を提供する。ファイル操作と検査はネットワークなしの別コンテナで実行する。応答不明の予約は再送しない。

機械検査は共通 Python 検査の結果を保存する。任意審査では匿名の差分・変更前コード・依頼・検査結果を渡し、6項目の根拠行を検証する。検査不能時は判定不能とし、失格、正確性と安全性、残りの項目の順に判定する。効率は別集計する。

根拠: `scripts/quality_benchmark/history.py`, `scripts/quality_benchmark/runner.py`, `scripts/quality_benchmark/judge.py`, `components/scripts/container-worker.sh`

## Hooks

### `components/hooks/auto-approve-readonly.sh`

Claude Code では PreToolUse、Codex CLI では PermissionRequest で動く共有 auto-approve hook。Read、session temp / session-listed file、read-only Bash、`git add`/`git commit -m`/`git fetch`/`git checkout main`・`git switch main` の narrow な allow-shape、session-approved tool category を自動承認する。Codex の安全な操作には PermissionRequest 専用の `hookSpecificOutput.decision.behavior: allow` を返し、古い PreToolUse invocation には neutral fallback を返す。Claude の PreToolUse response は従来どおり `decision: approve` である。Write / Edit / apply_patch は working repo（Claude/Codex 起動時の PWD が属する git リポジトリ）内であれば承認する。hook 自身はステージもコミットも行わない。Bash は quoted-delimiter heredoc body をプレースホルダーに置換した上で、`main` への `git commit` の拒否 → session-approved fast path → repo 内 `rm -rf` の自動承認 → `rm [-f] <literal-path>`（保護対象パス`is_rm_protected_path`を除く repo 内のみ。session-approved ファイル自身は保護対象のため対象外、issue #250）の自動承認 → destructive guard → write redirect → quote-aware segment 分割 → read-only 判定の順で評価し、分類不能な構文や write mode は通常許可フローへ戻す。`$()` は中身を再帰的に `is_safe_segment` で検証し、全て read-only であれば承認する（backtick と `<()` は常時ブロック）。詳細な許可順序・対象・除外条件および不変条件は `components/hooks/auto-approve-readonly.sh` の実装とコード内コメントを正本とする。decision log は `agent=claude|codex` と `session=<id|n/a>`、および hook 自身の実行時間 `duration_ms=<ms|NA>`（`$EPOCHREALTIME` 計測。bash 5.0 未満では `NA`）を含む。デバッグ専用の `--explain "<command>"` エントリポイント（issue #283）があり、通常の hook 判定パスとは独立して stdin を読まずに動作し、実際の判定関数（`is_safe_<name>_command` 群、`check_session_approved` 等）を再利用しながらコマンドがどのセグメントに分割されどう判定されるかを報告する（副作用なし）。

`git commit` の扱いは、コミット先のブランチで決まる。判定は `approval_safety_commit_target` が行う。

- **`main`**: session-approved があっても block し、decision log に残す。
- **名前付きの非 `main` ブランチ**: `git commit -m` を自動承認する。検証済みの `tool:git_write` があれば、他の形の `git commit` も承認する。
- **detached HEAD、またはブランチを特定できない場合**: 検証済みの `tool:git_write` があっても自動承認せず、通常の確認に戻す。`--explain` は `commit branch: unknown` と表示する。

repo 内の `rm` は、対象が未コミット・未追跡でも自動承認する。コミット済みの内容は Git から戻せるが、それ以外は戻せない。戻せる地点は、エージェントが作業ブランチへの直接コミットで残す。

`sed` の `e` / `w`、external command を pipe する `awk getline`、`awk` の `print`/`printf` 出力リダイレクト、file output 等を含む curl short-option cluster は read-only とみなさない。許可リストのコマンドでも、プログラムを実行する・ファイルへ書き込むオプション（`rg --pre`、`sort --compress-program`、`man -P`、`awk -f`、`curl -D <file>`、tmux format の `#(...)` 等）は通常許可フローへ戻す。判定は `_split_words` で引用符・エスケープを外した単語に対して行い、長いオプションの省略形、short-option cluster、オプションを生成しうる brace expansion も対象にする。`sed` と `awk` のスクリプトは文法に沿って走査し、正規表現や文字列の中の文字をコマンドと誤認しない。`fd -x` / `-X` は中のコマンドが read-only の場合だけ承認する。コマンドの解決や実行に影響する変数（`PATH`、`LD_*`、`GIT_SSH*` 等。一覧は `_is_execution_variable`）への代入と `for` 変数としての使用は承認しない。`tool:git_write` は `--upload-pack` / `--receive-pack` / `--exec` を含まない。`rg`・`fd` 等に渡る変数の値と、`xargs` が標準入力から受け取る引数は検査しない。

`.git`（配下と symlink 経由を含む）と agent 設定ファイル（`.claude/settings.json`・`.claude/settings.local.json`・`.codex/hooks.json`・`.codex/config.toml`・`.mcp.json`）への Write / Edit / apply_patch / `rm` は、ブランチの破棄で元に戻せないため working repo 内でも自動承認しない（`is_protected_config_path`）。検証済み session-approved に `file:` で列挙された Write / Edit / apply_patch は承認する。それ以外の repo 内の編集（hooks・tests・CI・docs を含む）は自動承認する。

Git write category は shared predicate により `+refspec` push、forced checkout/switch、forced branch deletion を除外する。write redirect 検出は quote-aware（シングルクォート内の比較演算子としての `>` を誤検知しない）で、`>&<数値fd|->` は fd 複製として background operator 扱いしない。

session-approved は検証マーカー（`session-approved.verified`）が存在し `approved_sha256` が現在の内容と一致する間だけ参照され（issue #516）、無効なら repository 未解決時と同じく通常の確認プロンプトへ fall back する。payload の cwd が、このセッションの `work-dir.txt` が指す linked worktree の中なら、main checkout 側の session-approved と session temp を使う（issue #759）。マーカーパスへの Write は block、Edit は確認、`rm` は自動承認しない。

環境変数をまとめて出力するコマンドは、destructive guard の直後に共有の判定で block し、decision log に残す。`printenv` は変数名がある場合だけ承認する（issue #692）。

セッション ID 解決は `components/hooks/lib/session-id.sh` を source して行う（`components/hooks/cleanup-session.sh` と共有）。優先順位は `CLAUDE_CODE_KIT_SESSION_ID` → `CLAUDE_CODE_SESSION_ID`（Claude Code のセッション ID env var） → payload の `session_id`（Codex の hook では `codex-<hash>` に変換し、Bash tool 側の `CODEX_THREAD_ID` hash と同じ名前にする。issue #541） → payload の `transcript_path` hash → `CODEX_THREAD_ID` hash → `process-<PPID>` fallback。承認ファイルの解決結果を通知するグローバル共有ポインタファイル（旧 `current-session-approved-path`）は issue #210 で廃止済み。

安全性が実行時変数に依存する危険操作（例: `rm -f "$VAR"`）は、hook がコマンドテキストを実行せずに値を検証できないため、read-only な解決ステップ → リテラル値埋め込みという2段階（resolve-then-embed、`AGENTS.md` に規約化）に分けることをエージェントに求める。hook はリテラル引数のみを `is_rm_protected_path`/`is_in_working_repo` と照合する（issue #248, #250）。

decision log（`logs/auto-approve/YYYY-MM.log`）には blocked の判定だけを追記する。approved と user_prompt は記録しない（issue #485）。

根拠: `components/hooks/auto-approve-readonly.sh:1-2751`, `components/hooks/lib/approval-safety.sh:1-578`, `components/hooks/lib/session-id.sh:1-123`, `AGENTS.md`

### `components/hooks/lib/approval-safety.sh`

PreToolUse hook で共有する Bash safety helper。system directory 破壊、block device 操作、fork bomb、history rewrite、force push、hard reset、checkout/restore dot、clean、forced branch deletion、stash drop/clear を破壊的操作として検出し、JSON block decision を生成する。Git force predicate は session-approved fast path と destructive guard で共有し、branch deletion は同一 shell segment 内の delete / force option だけを組み合わせる。

コンテナ worker（`CLAUDE_CODE_KIT_CONTAINER_WORKER=1`）では、`/tmp` のうち `/tmp/claude-code-kit/` の外への書き込みも判定する。`guard-destructive-cmd.sh` が Bash コマンドを、`auto-approve-readonly.sh` が Write / Edit のパスを検査し、該当すれば正しい保存先を示して block する。コマンドからは、リダイレクトの書き込み先と、`tee`・`touch`・`mkdir`・`mktemp`・`cp`・`mv`・`ln`・`install` の書き込み先を読み取る。引用符の中の文字列、コメント、heredoc の本文はデータとして扱い、`/tmp` の読み取りと `rm` は止めない。よくあるミスを止める検査であり、隔離ではない。変数で組み立てたパス、`cd` 後の相対パス、`bash -c` の文字列、他のプログラム内部での書き込み、Codex の `apply_patch` は検出しない。ホストの動作は変わらない（issue #675）。

環境変数をまとめて出力するコマンドは、ホストとコンテナの両方で block する（`approval_safety_dumps_environment`、issue #692）。対象は、実行するコマンドのない `env`、変数名のない `printenv`・`export`・`declare`・`typeset`、引数のない `set`、`/proc/<pid>/environ` の読み取りである。絞り込んでも秘密の値が会話記録に残りうるため、後ろにパイプやリダイレクトが続いても止める。block の理由には、変数名を指定する `printenv <NAME>`、変数名だけの一覧、`session-paths.sh` を示し、環境変数の値は含めない。変数名を指定した確認と `env A=b <command>` は止めない。書き込み先の検査と同じ走査（`_approval_safety_scan`）を使うため、引用符・コメント・heredoc の扱いも同じである。これも、よくあるミスを止める検査である。`bash -c` の文字列、`sudo -E env` のようなオプション付きの前置き、`find -exec` の中、他のプログラム内部での出力は検出しない。

`main` への `git commit` も、ホストとコンテナの両方で block する。`approval_safety_commit_target` がコミット先を `none`・`main`・`named`・`unknown` に分け、2つの hook が同じ結果を使う。

- **コミット先の追跡**: payload の `cwd` から始め、`cd`、`git -C`、`git switch` / `git checkout` を順に反映する。`git switch -c x && git commit` は止めず、`git switch main && git commit` は止める。サブシェル内のディレクトリ移動は、その中だけで有効とする。
- **切替の範囲**: ブランチの切替は worktree の git ディレクトリごとに記録する。同じ worktree なら、サブディレクトリへの移動後やサブシェルの終了後も有効で、別の worktree には影響しない。
- **切替とみなす条件**: Git が確実にブランチを変える形だけを切替とみなす。`git checkout HEAD`、ファイルの復元（削除済みの追跡ファイルを含む）、存在しない名前、既存名への `-b` / `-c` では、現在のブランチのままとする。未知の引数を新しいブランチ名とみなすと、`main` へのコミットを見逃すためである。`-` と `@{-N}` は直前のブランチへ解決し、`--detach` とコミットの指定は detached HEAD とする。
- **`main` の判定**: HEAD の完全な ref が `refs/heads/main` かどうかで決める。短縮名は、同名のタグがあると `heads/main` になるため使わない。
- **データの除外**: 同じ走査を使うため、引用符の中の文字列と heredoc の本文にある「git commit」は対象にしない。
- **限界**: 変数を含むパス、alias、スクリプト経由のコミットは `unknown` となり、block も自動承認もしない。payload に `cwd` がない場合も同じである。未コミットの変更との衝突など、実行時の理由による切替の失敗は予測しない。同じコマンド内の `git branch` や `git fetch` で作るブランチは見えないため、`main` 上で続けて切り替えてコミットすると block する。`git switch -c` を使えば止まらない。

根拠: `components/hooks/lib/approval-safety.sh:1-578`

### `components/hooks/lib/session-id.sh`

`components/hooks/auto-approve-readonly.sh` と `components/hooks/cleanup-session.sh` が共有するセッション ID 解決 helper（`session_id_resolve`/`session_id_sanitize`/`session_id_hash_key`/`session_id_is_codex_hook`）。両ファイルに重複していたロジックを一本化した。repository 別のキーを求める `repo_key_resolve` と、セッション状態のキーを求める `session_repo_key_resolve` も持つ。後者は `session-paths.sh` と `auto-approve-readonly.sh` が使い、`container-worker.sh` はコンテナ名と `TMPDIR` を worktree ごとに分けるため前者を使う（issue #759）。`components/commands/*.md` は任意のユーザープロジェクトディレクトリで実行されるためこのファイルを `source` しない。以前は同じ解決式を各 `components/commands/*.md` にインライン展開していたが、この式自体（brace expansion・代入への command substitution）が `/work-multi` の worktree 隔離セッションで harness に拒否されていたため、現在は `components/hooks/lib/session-paths.sh` 経由で間接的に再利用する（issue #316）。

根拠: `components/hooks/lib/session-id.sh:1-123`

### `components/hooks/lib/workflow-status.sh`

`components/hooks/cleanup-session.sh` と `components/hooks/tmux-agent-status.sh` が共有する Stop の workflow 状態判定 helper（`workflow_stop_state`）。`last_assistant_message` の最後の非空行の `[workflow-status:<state>] <要約>` から `approval`・`answer`・`subagent`・`complete` を読み、実行中・待機中の subagent があれば `complete` と状態行なしを `subagent` にする。判定できない場合（状態行なし、不正な JSON、`jq` なし）は `none`。`cleanup-session.sh` は `complete` のときだけ session state を削除し、`tmux-agent-status.sh auto` は状態ごとに 🔔・💬・⏳・✅ を選ぶ。`notify-slack.sh` は独自のパーサを持つため、状態名の語彙を変える場合は両方を更新する（issue #539）。

根拠: `components/hooks/lib/workflow-status.sh:1-35`, `tests/hooks/test-workflow-status.sh`

### `components/hooks/lib/session-paths.sh`

`components/commands/task.md`・`docs-sync.md`・`git-pr.md`が `source` ではなく `bash .claude/hooks/lib/session-paths.sh <session-approved|session-verified|session-tmp-dir|approved-scope>`（Codex: `.codex/...`）として直接実行するセッションパス解決 CLI（issue #316）。内部で `session-id.sh` の `session_id_resolve` を再利用し、標準出力へ絶対パスを1行返す。session state は repository 別で、repo-key（`<basename>-<hash8>`）は `session-id.sh` の `session_repo_key_resolve` が `git rev-parse --show-toplevel` から導出し、repository 外では exit 1 となる（issue #515）。linked worktree の中では、main checkout 側の同じセッションの `work-dir.txt` がその worktree を指す場合だけ、main checkout の repo-key を返す。親が worktree の中でスクリプトを実行しても承認記録を見つけられるようにするためである。`work-dir.txt` は、symlink でない通常ファイルに、実在するディレクトリの絶対パスが1行だけあり、正規化後に worktree のルートと一致する場合だけ有効とする。それ以外、main が bare リポジトリの場合、セッション ID が `container-worker` の場合は、worktree 自身の repo-key を使い、無関係な worktree に承認を流用しない（issue #759）。`session-approved` モードは `components/hooks/cleanup-session.sh`/`components/hooks/auto-approve-readonly.sh` と同じ formula（`CLAUDE_CODE_KIT_SESSION_APPROVED_FILE` → `CLAUDE_CODE_KIT_SESSION_DIR` → `CLAUDE_CODE_KIT_STATE_HOME`/`XDG_STATE_HOME` の順にオーバーライドを尊重）で解決し、`session-verified` は検証マーカー（`<session-approved>.verified`）、`approved-scope` は session tmp 配下の承認範囲ブロック `approved-scope.txt`（issue #516）、`session-tmp-dir` モードは `CLAUDE_CODE_KIT_TMP_ROOT`（既定 `/tmp/claude-code-kit`）配下の絶対パスを返す。安定したセッション ID がなく `process-<PPID>` になる場合は、パスを返さず、対処（`CLAUDE_CODE_KIT_SESSION_ID` の指定）を示して exit 1 とする。呼び出しごとに値が変わり、保存した承認記録を二度と見つけられないためである。パスを直接指定するオーバーライドは ID がなくても使える（issue #658）。`install.sh` が `components/hooks/lib/*.sh` を `.claude/hooks/lib/`・`.codex/hooks/lib/` へ symlink することで、`components/commands/*.md` からインストール済みパス経由で直接実行できる。

根拠: `components/hooks/lib/session-paths.sh:1-86`, `components/hooks/lib/session-id.sh:86-123`, issue #316, issue #759

### `components/hooks/guard-destructive-cmd.sh`

PreToolUse Bash guard の互換 wrapper。Bash 以外は何も出力せず終了する。Bash の場合は `components/hooks/lib/approval-safety.sh` を読み込み、破壊的操作に該当する場合、環境変数をまとめて出力する場合、`main` へ `git commit` する場合、コンテナ worker で session temp の外の `/tmp` へ書き込む場合だけ JSON block decision を返す。平文 stdout は出力しない。`main` の保護をここにも置くのは、Codex CLI では `auto-approve-readonly.sh` が権限の確認時にしか動かないためである。

根拠: `components/hooks/guard-destructive-cmd.sh:1-40`, `components/hooks/lib/approval-safety.sh:1-578`

### `components/hooks/cleanup-session.sh`

Stop hook。応答が `[workflow-status:complete]` で終わり実行中の subagent がいない（共通 helper `workflow_stop_state` が `complete` を返す）場合に限り、`components/hooks/lib/session-id.sh` を source してセッション ID を解決し、現在の hook セッションに対応する `sessions/<session-id>/`（repository 別 `<repo-key>/session-approved` を含む）を再帰削除する（`STATE_ROOT/sessions` 配下限定・symlink 非追従・他セッションは保持。issue #515）。SESSION_TMP_DIR（`/tmp/claude-code-kit/<session-id>/<repo-key>/`）は削除しない。Stop hook はターン終了ごとに発火するため、スキル間（`/task` → `/docs-sync` → `/git-pr`）で temp ファイルが消えてしまう問題を避けるためである。SESSION_TMP_DIR の保持期間と削除時期は host OS の `/tmp` policy に依存し、repository からは確定できない。

根拠: `components/hooks/cleanup-session.sh:1-52`

詳細（生成される中間ファイルと削除タイミング全体）: `docs/L3_implementation/intermediate-files.md`

### `components/hooks/tmux-agent-status.sh`

Standalone helper called by Claude Code / Codex hooks to display AI agent status as an emoji prefix on the current tmux window title. Takes one optional argument (🔵, 🔴, ✅, or `auto`); with `auto` it reads the hook JSON from stdin and picks the same icon as the Slack notification (🔔 approval/notification, 💬 answer, ⏳ waiting for subagents, ✅ complete or plain response end; working 🔵 is unchanged); when called with no argument, enters clear mode — strips the emoji prefix and renames the window to the clean name without adding a new emoji. Silently exits when `$TMUX` is unset (no-op outside tmux). Uses `$TMUX_PANE` when available to target the current pane's window, strips repeated known status prefixes before setting the new one, and treats `tmux rename-window` failure as a silent no-op. With `TMUX_AGENT_STATUS_DEBUG=1` it also appends one best-effort line per rename to `diagnostics/tmux-agent-status/debug.log` (temporary diagnostic, issue #543; the `diagnostics/tmux-agent-status/` directory, README included, is gitignored and machine-local, and must be created by hand). Registered as independent entries in `install.sh` via `configure_claude_hooks` / `configure_codex_hooks`.

Semantic mapping: `UserPromptSubmit` / `PreToolUse` / `PostToolUse` → 🔵 (executing or execution resuming), Claude Code `Notification` and `Stop` → `auto` (Codex keeps explicit 🔴 for `Notification` and ✅ for `Stop`). `PreToolUse`-style events keep 🔵; the installer excludes `idle_prompt` from the Claude `Notification` hooks by matcher. `PreToolUse` and `PostToolUse` are included so permission/input acknowledgements that do not emit `UserPromptSubmit` can still return the tmux prefix to executing state. The installer registers this helper in each agent’s project-local hook settings; it accepts no argument to clear the prefix.

根拠: `components/hooks/tmux-agent-status.sh:1-111`, `install.sh:63-142`

### `components/hooks/notify-slack.sh`

`CLAUDE_CODE_KIT_CONTAINER_WORKER=1` のときは、トークンやイベントを読み込む前に正常終了する（終了コード 0）。Codex の権限確認から直接呼ばれた場合も送信しない。変数が未設定または `0` のホストでは通常の通知処理を行う。

Claude Code と Codex の `Stop`、利用可能な CLI の `Notification`、Codex の自動承認を行わない `PermissionRequest` から呼ばれる。明示的なワークフロー状態と、Claude Code の子エージェント実行状況を使って見出しを選ぶ。実行中の子がいる場合は完了より待機を優先する。通常の `Stop` は応答終了となり、メールアドレス・ホームディレクトリ・認識できる認証情報などを含む行を除いた短い抜粋を付ける。共有トークンでループバックの notify-server に認証付き JSON を送信し、サーバーが Slack へ転送する。

`TMUX_DASHBOARD_BASE_URL` と `TMUX_PANE` からペイン詳細 URL を組み立て、notify-server に渡す `text` の最終行に加える。

通知本文のプロジェクト名と relay の `repo` には Git 作業ツリーの最上位名を使う。linked worktree で共有 Git ディレクトリが `.git` の場合は、その親の名前を使う。作業ツリーを取得できない場合は `cwd` の末尾のディレクトリ名を使う。

根拠: `components/hooks/notify-slack.sh`, `components/hooks/auto-approve-readonly.sh:1612-1623`, `install.sh:103-144`


## Templates

`components/templates/issue.md` は issue draft、`components/templates/pr.md` は公開用 PR body、`components/templates/readme.md` は README scaffold の template である。実体は repository の `components/templates/` に保持し、`install.sh` が各ファイルを `.claude/templates/` と `.codex/templates/` へ symlink する。template を使う commands は実行 agent に応じた installed path を参照する。`/docs-sync` 向けの内部引き継ぎ（`Specific docs sections to update` の `file:line-range` citation 等）は公開 PR 本文から分離され、`/task` が `${SESSION_TMP_DIR}/docs-sync-handoff.md` へ書き出して `/docs-sync` が再利用する（issue #307, #583）。

根拠: `components/templates/issue.md:1-36`, `components/templates/pr.md:1-44`, `install.sh:13-29,264-291`, `components/commands/task.md:13-15`, issue #307, issue #583

## Playbooks と Principles

`components/playbooks/` は、作業の種類（`feature` / `bugfix` / `refactoring` / `general`）ごとの進め方と、探索のためのモジュール（`investigation` / `prototype`）を置く。`components/principles/` は設計判断の基準を1原則1ファイルで置く。Playbook は `/task` Phase 1 の Step 1〜3 だけで使う。原則はそれに加えて、`/task` Phase 3 の修正と `/review-merge` のレビュー（issue #640）、`/mtg` の提案・見解（issue #661）、`/task-manager` のプランの比較・統合（issue #684）でも使う。

- **索引**: 選び方、優先順位、発動条件の正本は `INDEX.md` だけである。発動条件に合う原則だけを全文 Read し、Phase 1 では当てはまる Playbook もすべて選ぶ。読み込み量を抑えつつ、一覧の1行だけを根拠にした適用を防ぐためである。同じ理由で、ワイルドカード指定などの一括読みと、同じ会話での再読を禁止する（issue #649）。
- **Playbook の組み合わせ**: Playbook は `/task` の基本 ToDo に手順を差し込む同列のモジュールで、主と補助の区別はない。1つだけを選ばせると、不具合修正と構造の変更のような複数の性質を持つ作業を扱えないためである。`general.md` だけは受け皿で、`bugfix.md`・`feature.md`・`refactoring.md` のどれにも当てはまらない場合に選ぶ。
- **探索のモジュール**: `investigation.md` と `prototype.md` は、変更の種類を表す Playbook に加えて使い、単独では選ばない。どちらも承認前の `現状確認` と `プラン案策定` に差し込み、上流の構造的な欠陥を証拠で示せた場合は、中断の推奨へ進む。
  - `investigation.md` は、`/how` と `/why` の手順を複製せずに参照し、必要なだけ併用・反復する。確認した事実と未確認を分け、事実だけをプランの根拠にする。答えで判断が変わらなくなったら終える。
  - `prototype.md` は、設計の分岐を1つ、多くても2案の使い捨ての実験で決める。書き込みは `$TMPDIR/proto/` の中だけとし、実験のためのリポジトリへの書き込み、新規パッケージの導入、外部との通信は、承認後も禁止する。承認前は読み取り専用マウントもリポジトリを守るが、承認後の制限は文書の規則だけである。持ち帰るのは観測した事実と判断の根拠で、試作コードは流用しない。
- **Playbook の形式**: 見出しは「発動条件」「差し込む手順」「完了の証拠」の3つに揃える。差し込み先は基本 ToDo の項目に限り、一部の項目だけに差し込んでもよい。
- **Playbook と他の文書の境界**: 承認ゲートや Phase 2 以降を `/task` が所有することは、`task.md` と `INDEX.md` だけに書き、各 Playbook では繰り返さない。`INDEX.md` にも書くのは、`/work-host` が `task.md` を読まないためである。Playbook が名前を挙げる原則は、中核の1〜3件に限る。一括読みと、原則の変更に伴う広い修正を防ぐためで、一般的な原則は `INDEX.md` の発動条件から選ぶ（issue #765）。
- **優先順位**: 確認済みのユーザー指示、必ず守る制約（L0・セキュリティ・`coding-*.md`）、原則、曖昧な issue の実装メモ・暗黙の慣習の順である。曖昧な記述や慣習が原則を黙って上書きするのを防ぐ。承認ゲート、L0 の直接編集禁止、セキュリティ・プライバシーの指摘は、この順位では解除されない。
- **指示との衝突**: 指示や issue の記述が原則とぶつかる場合は、懸念と代案を示し、ユーザーが明示的に確認した場合だけ指示を優先して、ユーザー決定事項として記録する。
- **上流の制約**: `foundational-thinking.md` は、ロジックより先に入出力のデータの形を決め、不足を下流で補わないことを求める。`redesign-from-first-principles.md` は、範囲内の案が回避策にしかならない場合に、中断して上流を先に直すことを勧めるよう求める（issue #681）。
- **範囲**: 原則は承認範囲を広げる理由にならない。方法・範囲・完了条件を変える場合、Phase 1 では Step 3.0 の再承認を得て、Phase 3 では `hold` で停止する。
- **記録**: Phase 1 の内部プランと PR 本文には、使ったすべての Playbook とそれぞれの1行の理由、判断を変えた原則だけを書く。PR 本文は `components/templates/pr.md` の `Playbook and principles` の固定形式に従い、`scripts/analyze_playbook_principles.py` が集計する。効果を後から確かめて見直すためである（issue #651）。
- **配布**: `install.sh` が両 agent へ symlink する。Playbook と原則は backnotprop/pstack（MIT License）を参考に書き直したもので、ライセンス全文は `components/principles/LICENSE-pstack` に置く。原則の `curate-principles.md` と `least-privilege-and-separation.md` は pstack に由来しない独自のものである。
- **サイト**: `site/` の英・日・中の開発者向けページに、原則の名前と簡潔な説明を載せる。サイトは参考資料であり、ユーザーが明示的に指示したときだけ更新する。サイト内で整合し、`site-build` が通る限り、現在の実装とのずれを許容する。原則の追加・変更のたびに3言語を同時に直す負担を避けるためで、テストでも一致を検査しない（issue #763）。索引とサイトに原則の個数は書かない。

根拠: `components/principles/INDEX.md`, `components/playbooks/`, `components/commands/task.md:122-165`, `components/commands/task.md:342-349`, `components/commands/review-merge.md:208-219`, `components/commands/mtg.md:52-81`, `site/developer/index.md`, `site/ja/developer/index.md`, `site/zh/developer/index.md`, issue #628, issue #630, issue #640, issue #649, issue #661, issue #681

## Tests

`tests/hooks/test-approval-hooks.sh` は PreToolUse hook の shell verification である。破壊的 Bash block、session-approved があっても破壊的操作を block すること、read-only approval、session-approved approval、session temp boundary、repo 内の編集・削除の承認が HEAD・index・作業ツリーを変えないこと、`main` への `git commit` の block と非 `main` での承認、detached HEAD・ブランチ不明では `tool:git_write` があっても承認しないこと、同じ worktree 内での切替の追跡と別 worktree の分離、ブランチを変えない `git checkout` / `git switch` の後のコミット、`main` と同名のタグ、quoted heredoc と nested subshell の走査、`guard-destructive-cmd.sh` の JSON block output、コンテナ worker だけで働く `/tmp` への書き込みの block/allow 境界、環境変数の一括出力の block と変数名を指定した確認の allow を検証する。`rm [-f] <literal-path>` は repo 内 path を positive case、repo root・`.git`・変数・glob・session-approved 自身を negative case として固定する。さらに issue #261 の回帰防止として、absent な session-approved への初回実承認 write は通り、exists-empty から実内容への拡張は block される Write-handler state transition を固定する。

根拠: `tests/hooks/test-approval-hooks.sh:1-2404`

`tests/commands/test-mtg.sh` は exact `agenda` label による単独委譲とバッチ全体の停止、非線形の検討、明示指示だけでの `/new-issue`、ユーザー主導の close、command/skill contract を静的検証する。提案前の検討と L0・原則の参照、ファイルの読み方、番号確定までの待機、時刻の取得、事実どおりの議事録も検査する（issue #661）。

根拠: `tests/commands/test-mtg.sh:1-86`

`tests/commands/test-coding-guidelines.sh` はReact/Next.js layerの依存順、代表anti-pattern、task の routing、およびcoding commandにlocal absolute pathやrepository名が混入しないことを静的検証する。

根拠: `tests/commands/test-coding-guidelines.sh:1-55`

`tests/commands/test-workflow-contracts.sh` は `/docs-sync`・`/init-docs`・`/task`・`/git-pr` の責務境界を静的検証する。`/docs-sync` が実装と承認済みプランから一意に定まる文書化を再確認せず、未解決の文書化判断だけを確認対象にする契約も固定する（issue #354）。`/concept-maker` が承認後に PR 経由で merge まで進むこと、merge のスクリプトを `origin/main` から取り出すこと、どの command も `main` への直接 merge・push を指示しないことも検査する（issue #599）。承認時の要約の構成、内部プランの保持、テスト規則の正本が1か所であることも固定する（issue #609, #610）。廃止した `/patch`・`/patch-merge` への参照が残っていないこと、`/docs-sync` の更新不要時の終了条件も検査する（issue #628）。`/how`・`/why` の実体、read-only の明記、出典、特定の agent に固有の起動ツール名がないこと、両 `AGENTS.md` とサイト3言語への掲載も検査する（issue #634）。レビュアーによる原則の独立選択、プライマリレビュアーへの索引の受け渡し、`approved_plan` の限定、原則違反の blocking の境界も検査する（issue #640）。原則ごとに変えた判断の表示と、中断を勧める出口の契約も検査する（issue #681, #750）。`task.md` が worker に読み取り専用の `gh` を認め、GitHub への書き込みを禁止することも検査する。

既読ファイルの再利用（`/task`・`/docs-sync`）と、レビュアーの読み取り範囲も検査する（issue #649）。PR 本文から原則とプランの比較の記録を除くコマンドは、`review-merge.md` から取り出して実行し、動作を確かめる。`principle-improvement` が read-only であることも検査する（issue #651）。監査の手順、提案の上限と優先順位、ユーザーの選択前に着手しないことも検査する（issue #679）。issue テンプレートの既存4見出しと任意項目、`/new-issue` の任意項目の規則、`/task` による事実の再利用も検査する（issue #723）。直接コミットの規則と最終コミットの省略、廃止したコミット用コマンドと自動コミットへの参照が残っていないことも検査する。コミットメッセージに `Co-Authored-By:` やメールアドレスを含む trailer を書かない規則も検査する（issue #729）。ミス・停止の記録について、固定する head の限定、修正の push への同梱、push しない場面、失敗時の報告、別作業の記録の明示、追記用の `/work` の提案がないことも検査する。Phase 1 の基本 ToDo について、4項目、承認済みタスクリストが唯一の進捗の基準であること、ToDo ファイルと作り直しの規則がないこと、Step 3.0 との関係、承認前の書き込みの境界も検査する。

根拠: `tests/commands/test-workflow-contracts.sh:1-630`

`tests/commands/test-playbooks-principles.sh` は、`INDEX.md` の一覧と実ファイルの双方向の一致、各ファイルの構成と行数、参照切れ、`/task` からの索引の参照、ライセンス表示、PR テンプレートの記録形式を検証する。資産の一覧はテストに持たず、ファイルと索引を直接比べる。文言は、承認ゲートと保護の維持、`/task` の所有範囲、範囲変更時の再承認と `hold` という安全境界だけを、要点の語で検査する。表現を整えただけで失敗するのを防ぐためである（issue #763）。Playbook については、3つの見出し、所有範囲の節がないこと、挙げる原則が1〜3件であること（コマンドや他の Playbook は数えない）、差し込み先が基本 ToDo の項目であることも検証する。`investigation.md` は `/how`・`/why` への参照と手順を複製していないこと、`prototype.md` は書き込み先と3つの禁止事項を検査する。一時コピーで一覧の行・ファイル・見出し・差し込み先・参照・隔離の指定を崩し、検査が失敗することも確認する。

根拠: `tests/commands/test-playbooks-principles.sh:1-178`, issue #628, issue #763, issue #765

`tests/install/test-install.sh` は project-local installer（agent 選択なしで両 agent を導入）の symlink 更新・hook 設定・既存指示保持・`AGENTS.md` 直接管理・旧 `CLAUDE.md` 構成からの自動移行・shadowing 警告・冪等性に加え、Playbook と原則の両 agent への導入、廃止した資産の symlink の除去、ユーザー所有ファイルの保持を検証する。`tests/install/test-global-install.sh` は global status line の導入と独立性を検証する。`tests/install/test-setup-statusline-for-codex.sh` は fresh config、`[tui]` 不在、既存 status line 置換、他設定の維持、再実行を個別に検証する。

根拠: `tests/install/test-local-install.sh:1-548`, `tests/install/test-setup-statusline-for-codex.sh:1-122`

`tests/hooks/test-session-paths.sh` は `components/hooks/lib/session-paths.sh`（issue #316）の functional test である。`session-approved`/`session-tmp-dir` 両モードの既定 formula、`CLAUDE_CODE_KIT_STATE_HOME`/`CLAUDE_CODE_KIT_SESSION_DIR`/`CLAUDE_CODE_KIT_SESSION_APPROVED_FILE`/`CLAUDE_CODE_KIT_TMP_ROOT` オーバーライドの優先順位、symlink 経由実行時の自己位置解決、不正引数時の異常終了、repository 別パス（repo ごとに別パス・同一 repo は同一パス・repository 外は exit 1）、安定したセッション ID がない場合の失敗と対処の表示を検証する。実際の linked worktree を使い、`work-dir.txt` が一致する場合だけ main checkout 側のパスを返すこと、一致しない・ない・不正な場合、main が bare の場合、`container-worker` の場合は worktree 自身のパスを返すこと、並行するセッションが互いの状態を使わないことも検証する（issue #759）。

根拠: `tests/hooks/test-session-paths.sh:1-339`

`tests/commands/test-work-multi.sh` は `components/commands/work-multi.md` が `EnterWorktree`/`ExitWorktree` に依存せず標準の `git worktree add --detach`（`<parent>/<repo>-worktree-N`、一時ブランチなし）・`${SESSION_TMP_DIR}/work-dir.txt`・`.claude`/`.codex` シンボリックリンク・コンテナ worker 有効化・`commands/work.md` への委譲で構成されゲート定義を重複していないこと、`components/skills/work-multi/SKILL.md` と `components/skills/work/SKILL.md` の契約、`components/commands/work.md` の `work-dir.txt`・linked worktree 検出・Phase 3 の clean merged owned worktree 自動削除、`AGENTS.md`（管理ブロック外）の `/work-multi` 案内、lazy linker と shared status helper の契約を静的検証する。`tests/scripts/test-worktree-status.sh` は manifest 記録済み symlink を除外しつつ、実際の変更、`work-dir.txt` 経由の linked worktree 解決と不正値拒否、単体 `/work` 相当の通常 status を保持することを functional に検証する。

根拠: `tests/commands/test-work-multi.sh:1-138`

`tests/commands/test-work-host.sh` は、`work-host.md` に書かれたコマンドを取り出して実行する。入力の検証、toolkit の資産の固定（作業ツリーや対象リポジトリの偽の `components/` を使わないこと、取り出せない場合の停止）、レビュー用データから2つの節を除くこと、結果コメントを `/review-merge` のコマンドでも読めることを確かめる。通常経路の仕様に依存しないこと、参照する資産が実在すること、`git-pr.md` の呼び出し契約、`AGENTS.md` とサイト3言語への掲載も検査する。`install.sh` による両 agent への配布と再導入の確認には PyYAML が必要で、ローカルではなければその確認だけを省き、CI では失敗する。

根拠: `tests/commands/test-work-host.sh:1-217`, issue #735

`tests/commands/test-task-manager.sh` は `/review-merge` が単発 read-only レビュー・merge の唯一の正本であること（caller I/O 契約・任意の `rebuttals` 入力・初回レビューでの実装者根拠除外・一次証拠による最大1回再評価・観点 6 反証不可、全モードでの編集・commit・push 禁止、6観点・判定フォーマット・セキュリティ観点・無効判定上限・共通の merge 手順への委譲・stash 不在・`task.md` Phase 3 への正本依存の不在・実行環境固有ツール名の不在）、`task-manager.md` Phase 3 だけが、最大3回（再評価を含む）のリトライループ・blocking 指摘の `fix`/`rebut`/`hold` 分類・1行 disposition の PR コメント記録・修正の push を所有し、`task.md` がそれを複製しないこと（issue #574, #739）、および input boundary、input-order、embedded delivery mechanics の absence、partial completion、直列モデル（完全直列で1件ずつ処理、`#(k+1)` は `#k` の squash merge 後に起動、per-issue worktree 不使用、共有 working tree でのブランチ作成、`MAX_TASK_WORKERS = 1`、`Predecessor` 系 payload の不在、削除済みコマンド参照の不在）、コンテナ worker の契約（承認前の読み取り専用、issue 番号なしの作業）を検証する。

worker への指示が、専用のファイル読み取りツールの使用と再読の禁止を含むことも検査する（issue #649）。専用ツールがない場合だけシェルでの読み取りを認め、拒否や失敗では切り替えない条件が、`task.md` と worker への指示の両方にあることも検査する（issue #720）。リポジトリのファイル編集に専用ツールを使う規則が、`task.md` と worker への指示の両方にあることも検査する（issue #691）。親のファイルの読み書きの契約と、親が参照する `task.md` の節が存在することも検査する（issue #653）。`--agent` の検証・引き継ぎ・全 `resume` への適用と、親のセッション ID の契約も検査する（issue #658）。中断の推奨を中継し、worker を再開せずに停止する契約も検査する（issue #681）。中断後の上流 issue について、明示的な承認、`blocked_by` の向き、`pending` を付けないこと、失敗時に取り消さないことも検査する（issue #750）。プランの比較の候補・独立性・代替・省略・4基準、親による原則の参照、最終プランと記録の受け渡し、PR テンプレートの記録形式も検査する（issue #684）。どちらの候補の環境・導入の警告も残し、要約と最終報告に出す契約も検査する（issue #758）。3つの入口が作業を始める前に `--no-container` を拒否すること、ホストの worker とレビュアーの経路が残っていないこと、Docker を使えない場合に `/work-host` を自動で始めないこと、`--no-container` の残存箇所、`AGENTS.md` の管理ブロックの一致も検査する（issue #739）。レビュアーの既定のコンテナ実行、停止時の案内、ホスト用コマンドと `container-worker.sh` のモデル・拒否規則の一致も検査する（issue #664）。実装を担当しない候補をレビュアーとすること、全ラウンドでの `reviewer_agent` の受け渡し、新しい会話でのレビュー、失敗時に別の agent へ切り替えないことも検査する（issue #712）。`--agent` 明示時に `second-opinion` を省略して `Not run:` を記録し、計画・実装・PR レビュー（新しい読み取り専用コンテナと新しい会話で、実装・計画・前回レビューの会話を `resume` しない）をすべて指定された agent で行うことも検査する（issue #770）。blocking の適格基準、反証の理由、再レビューの範囲、結果コメントの投稿と失敗時の停止も検査する。過去の結果コメントを選ぶコマンドと、今回の投稿が届いたかを確かめるコマンドは、`review-merge.md` から取り出し、同じ文書の投稿形式で作ったコメントに対して実行する。Phase 3 の修正を新しい会話の `start --approved` で行うこと、修正 worker の payload の項目、payload が読むよう指示する `task.md` の節の存在も検査する（issue #768）。

根拠: `tests/commands/test-task-manager.sh:1-640`

`tests/commands/test-task-manager-parent.sh` は、`task-manager-parent.md` の `take-sub-issue` を取り出し、本物の Git で実行する（issue #775）。子ごとに1コミットの一直線の履歴になること、再実行と commit 前の中断からの継続、親ブランチから始まっていない子の拒否、失敗時に取り込み済みの子が残ること、子のブランチの残存を確かめる。`pending-log.sh` を通した記録の引き継ぎから、`main` に入った後の重複防止までの流れと、`work.md` からの引き渡し、参照する `task-manager.md` の節の存在も検査する。`pending` の sub-issue を外し、承認を待ち、close しない契約も検査する（issue #777）。

根拠: `tests/commands/test-task-manager-parent.sh`

`tests/scripts/test-container-worker.sh` は偽の `docker` を使う `container-worker.sh` の functional test である。マウントの範囲と読み取り専用指定、承認後に `--approved` を付けた `start`・`resume` だけが書き込み可になること、承認記録がない・一致しない場合の拒否、同じ `session_id` での再開、失敗・timeout・シグナル中断の報告とコンテナの除去、広すぎる共有フックのリポジトリを渡さないこと、存在しない保護対象の扱い、Docker に確認できない場合の報告、名前が衝突した別コンテナを消さないこと、worker に session temp の `TMPDIR` を渡し、CLI の起動前に作ること、agent の異なる読み取り専用の実行だけが並行でき、書き込みできる実行は他と重ならないこと、`stop` が対象リポジトリの全コンテナだけを消すこと、linked worktree での実行・マウント隔離、`work-dir.txt` 解決と不正値拒否、対象の worktree の中からでも main checkout 側の承認記録で再開でき、コンテナ名と `TMPDIR` は worktree ごとに分かれること、正規化後パスが `$TOOLKIT_ROOT` と一致する場合の拒否（自己ホスト隔離ガードとメイン==toolkit の重複排除）、別 Git ディレクトリ（submodule）の拒否を検証する。Codex では、実行・再開・login・build の引数、専用 volume、API キーを渡さないこと、JSONL の異常系の判定、timeout・中断時の `session_id` の回収も検証する。`agy` でも同じ項目に加え、指示が1件の `user` イベントとして変わらずに届くことを検証する。`review` では、3つの agent のそれぞれについて、起動引数、マウントの完全一致、専用 volume、省略時に `agy` を使うこと、承認記録があっても読み取り専用であること、広すぎるディレクトリと不正な option の拒否、Docker・ログインがない場合の失敗を検証する。イメージがない場合に `start`・`resume`・`review`・`login` が build して続行すること、イメージがあれば build しないこと、build の失敗と Docker に接続できない場合を別のエラーで報告することも検証する（issue #676）。Claude Code の `start` と `resume` が、コミットの attribution を空にする設定を渡すことも検証する（issue #729）。偽の `gh` を使い、3つの agent の `start`・`resume`・`resume --approved` で GitHub のトークンが決まった優先順位で渡ること、得られない場合も起動すること、`review` に渡らないこと、値が引数・出力・実行ログに出ないこと、トークンを渡す実行で Docker のログを止めることも検証する。

根拠: `tests/scripts/test-container-worker.sh`

`tests/scripts/test-container-worker-docker.sh` は、偽の `docker` では確認できない隔離を実際の Docker で検証する integration test である。Claude Code・Codex CLI・Antigravity CLI のそれぞれについて、イメージの build と CLI の起動、他の CLI を含まないこと、`python3` が PyYAML を読み込めること、`gh` が動くこと、渡した GitHub のトークンを `start` の `gh` が使い、`review` には届かないこと、トークンを持つ worker の出力を Docker が記録しないこと、API キーが届かないこと、承認前の読み取り専用、承認後の編集と commit（再開した会話と、`start --approved` による新しい会話の両方）、承認後も保護対象・toolkit・共有フックが読み取り専用であること、`mktemp` と `session-paths.sh` が同じ session temp ディレクトリを使うこと、マウントの一覧、正常終了・失敗・timeout・SIGTERM 後のコンテナの除去、残留コンテナの `stop` を検証する。異なる agent の読み取り専用の実行が並行でき、その間は書き込みできる実行が拒否されることも確認する（issue #684）。3つの agent の `review` では、`/tmp/claude-code-kit/` 配下の実パスを使い、レビュー用データを読めること、リポジトリとともに書き込めないこと、実マウントの一覧、一時ディレクトリが使えることを確認する（issue #664）。Dockerfile の変更でイメージがなくなった状態から、`start` と `review` が自動で build して完了することも確認する（issue #676）。3つのイメージが `base` を共有することも確認する。Claude Code のイメージ内で、リポジトリを読み取り専用でマウントし、ネットワークなしで `test-link-worktree-untracked.sh` と `test-merge-pr.sh` が成功することも確認する（issue #742）。さらに Claude Code のイメージで、toolkit 自身を linked worktree で変更する構成（メインリポジトリと `$TOOLKIT_ROOT` が同じ）を検証する。対象は、`$TOOLKIT_ROOT` での実行拒否、`work-dir.txt` を使う `start` と `resume --approved`、承認前後の読み取り専用、コンテナ内の実マウント一覧の完全一致（重複なし）、`link-toolkit` から `worktree-status.sh`・`unlink`・`--force` なしの `git worktree remove` までの流れである。この構成で、承認前の worker が記録を保存できずに失敗を返すことと、ホストで保存した記録を承認後の worker が取り込んで commit できることも確認する。`scripts/aggregate_native_logs.py` が worker の volume のログを集計し、volume を変更せず、存在しない volume を作らないことも確認する（issue #690）。worker の応答は偽の CLI が返す。

根拠: `tests/scripts/test-container-worker-docker.sh`, `tests/fixtures/container-worker/`, issue #621, issue #657, issue #659, issue #664, issue #671, issue #676, issue #742

`tests/scripts/test-merge-pr.sh` は偽の `gh` を使い、CI の成功・失敗・未完了・スキップ・0件、ゲート初回導入と不正な成功の拒否、head のずれなどの停止条件、merge の SHA 固定、merge 後の確認失敗、同期失敗と linked worktree のメインリポジトリ自動 `main` 同期（clean/dirty/非 main/diverged）および `work-dir.txt` 解決・不正値拒否、merge 済みブランチの削除と、未 push・リモート不一致・upstream なし・worktree 使用中・リモート削除の拒否・fork での保持を検証する。`parent/<番号>-` のブランチについては、rebase merge で SHA が書き換わった後の確認・同期・削除、拒否時に squash しないこと、似た名前が squash になることを確かめる（issue #775）。linked worktree については、本物の Git で、detached worktree の作成から merge、ブランチ削除、強制なしの worktree 削除までを通し、未コミットの変更がある場合の保持も確かめる。

`tests/scripts/test-list-backlog.sh` は偽の `gh` を使い、`list-backlog.sh` の除外と似た issue の非除外、依存の連鎖、循環とその下流の区別、別リポジトリの同じ番号の blocker、`held` を含まない `unblocks`、取得の失敗・想定外の形・件数上限での停止を検証する（issue #693）。

`tests/scripts/test-require-pr-for-main.sh` は偽の `gh` を使い、ruleset の作成と読み戻し、`ci-gate` を必須にする条件、CI がない場合や check を取得できない場合、`--gate-pr`、既存の ruleset を変更しないこと、未対応リポジトリの後も処理を続けることを検証する。`tests/commands/test-workflow-contracts.sh` は、`ci-gate` の名前がスクリプトの定義と一致すること、`needs` の漏れがないこと、判定行が失敗・キャンセル・全件スキップで失敗することを検証する（issue #604）。

`tests/scripts/test-pending-log.sh` は本物の Git で、記録の形式と `issue_pr:` の検証、全 worktree で共通の保存先、取り込みの冪等性、中断後の収束、他ブランチの記録の保留と引き継ぎ、`origin/main` に入った後だけの削除、番号の補完、本作業と別作業の区別を検証する。同じ事象の並行保存、見出しや番号が食い違う場合の保持、別ブランチが取り込んだ後の補完、同じ issue の並行作業の分類と番号の取り違え防止、親から worker への引き継ぎ、ログの書き込み先のシンボリックリンクをたどらないことも検証する。

根拠: `tests/scripts/test-merge-pr.sh`, `tests/scripts/test-list-backlog.sh`, `tests/scripts/test-require-pr-for-main.sh`, `tests/scripts/test-pending-log.sh`, `tests/commands/test-workflow-contracts.sh`

`tests/scripts/test-link-worktree-untracked.sh` は lazy linker の functional test である。`prepare` が source と空 manifest だけを記録し、`link` が指定された untracked/ignored path だけを作成・manifest へ一度だけ記録すること、および `work-dir.txt` 経由でメインリポジトリから linked worktree へ link できることを確認する。tracked path、unsafe path、unavailable path は拒否する。`check-toolkit` は、本物の `install.sh` と `git worktree` で作った構成で、正常なリンクと実ディレクトリの受け入れ、追跡ファイルによる `.claude`・`.codex` の衝突と導入不足の検出、既存ファイルが変わらないことを確認する。`install.sh` が PyYAML を使うため、このテストにも PyYAML が必要である。

キャッシュが Git の無視対象なら、リンクを外した後もキャッシュを残したまま通常の worktree 削除が成功することを検証する。

根拠: `tests/scripts/test-link-worktree-untracked.sh:1-411`

`tests/scripts/test-check-delivery-snapshot.sh` は配送先スナップショットの取得（資格情報・ローカルパスを保存しない）・一致・新しいタグで停止しないこと・各種不一致の停止（キー名のみ出力）・`--scope` による承認記録だけの確認・親が Claude Code / Codex CLI / `agy` のいずれでも承認から `release` 後まで記録を確認でき、別セッションの承認は使えないこと（issue #658）・`work-dir.txt` 経由の linked worktree 解決と不正値拒否（issue #668）・その worktree の中からの確認と別の worktree からの停止（issue #759）・hook による Write block を検証する（issue #517）。`tests/scripts/test-verify-session-approved.sh` は verifier の通過・拒否・STOP・マーカー・固定 entry、`work-dir.txt` 経由の対象 worktree 検証と不正値拒否、その worktree の中からの検証と別の worktree からの拒否、hook の参照可否を検証する。`tests/scripts/test-rename-thread.sh` は Claude transcript への custom title 追記、session ID 不在時の no-op、空 title の拒否を検証する。`tests/scripts/test-worktree-status.sh` は manifest 記録済み symlink を除外しつつ、実際の untracked/modified path、`work-dir.txt` 経由の linked worktree 解決と不正値拒否、通常 worktree の status を保持する。

無視対象のキャッシュと記録済みのリンク・venv だけなら出力が空になり、追跡中の変更と未記録の未追跡ファイルを加えるとその2件だけが表示されることを検証する。

根拠: `tests/scripts/test-rename-thread.sh:1-48`, `tests/scripts/test-worktree-status.sh:1-150`

## Install and Status Line

`install.sh` は commands、hooks、scripts（`require-pr-for-main.sh` を除く）、skills、templates、playbooks、principles を Claude/Codex の target へ symlink し、`components/AGENTS.md` を対象 repo の `AGENTS.md` へ BEGIN/END マーカー付きブロックとして直接作成・置換・追記する（既存内容は保持、symlink も保持、#420, #594）。agent 選択メニューはなく両 agent を常に導入する。旧構成（`CLAUDE.md` + `AGENTS.md -> CLAUDE.md` symlink、dangling symlink、または管理ブロック付き `CLAUDE.md` のみ）は `AGENTS.md` 実体へ自動移行し、独立した `CLAUDE.md` が残存している場合（`CLAUDE.md -> AGENTS.md` symlink や `@AGENTS.md` インポートによる意図的併用を除く）は Claude Code のデフォルト（`claude-md-or-agents-md`）で `AGENTS.md` が無視される旨を stderr に `ACTION REQUIRED:` として警告する（#594）。hook 登録は `jq` 不在時に省略する。Claude Code の `Notification` hook は matcher `^(?!idle_prompt$).*` で登録して `idle_prompt` を除外し、同じ command が登録済みなら matcher を更新し、旧 `🔴`／`✅` の tmux 登録を削除する（#537）。登録後に、参照先スクリプトが存在しない toolkit 形式の hook 登録（削除済み hook の残骸）を `settings.local.json`・`hooks.json` から除去する（#512）。`install_global.sh` は独立した入口で `components_global/` の status line を選択した agent のユーザー環境へ導入する。

`components_global/scripts/setup_statusline_for_claude.sh` は `components_global/scripts/statusline.sh` を `~/.claude/statusline.sh` に symlink し、settings に `statusLine` を追加する。`components_global/scripts/setup_statusline_for_codex.sh` は既存 TOML の他設定を維持しながら `[tui].status_line` を `context-used`, `used-tokens`, `five-hour-limit`, `weekly-limit` へ冪等更新する。Codex は取得不能な項目を表示時に省略する。

根拠: `install.sh:13-300`, `install_global.sh:6-13`, `components_global/scripts/setup_statusline_for_claude.sh:6-57`, `components_global/scripts/setup_statusline_for_codex.sh:6-93`, `components_global/scripts/statusline.sh:10-83`

`scripts/aggregate_native_logs.py` は Claude Code の transcript（`~/.claude/projects`）と Codex のセッション（`~/.codex/sessions`）、およびコンテナ worker の Docker volume にある同じ形式のログを、読み取り専用で ISO 週（UTC）ごとに集計し、`(week, source, agent, model, repo)` 単位の行を `logs/native-weekly/summary.jsonl` へ追記専用で保存する。同じキーは再実行しても追記されず、`--check` は欠週を表示して終了コード1、`--backfill` は native log の保持期間内の欠週を追記する。model・cwd・turn が解決できないセッションは行にせず理由つきで報告する。`duplicate_reads` / `steps_to_first_read` は Claude Code のみで、Codex は構造化された read イベントが無いため `null`。

- **`source`**: `host` と `container` を1行に合算しない（issue #690）。追記専用のため、合算すると記録済みの週にコンテナ分を加えられないからである。`source` のない行（schema 1）は `host` とみなす。
- **欠けの判定**: 週・`source`・agent の単位で判定し、`missing_weeks` には週を表示する。読めなかった volume の分を、後から `--backfill` で追記するためである。
- **重複の排除**: 同じ `(source, agent, session_id)` のファイルが複数ある場合は統合し、共通の turn を1回だけ数える。
- **volume の読み取り**: `scripts/lib/container_logs.py` が、ローカルの worker イメージで読み取り専用・ネットワークなしのコンテナを動かし、ログのディレクトリだけを取り出して `.jsonl` を一時ディレクトリに展開する。同じ volume にあるログイン情報は取り出さない。存在しない volume は作らず、イメージの取得や build もしない。
- **読めない場合**: ホスト側の集計は続け、理由を `container_logs` に出す。
- **対象外**: Antigravity CLI のログは、ホスト・コンテナのどちらも集計しない。

根拠: `scripts/aggregate_native_logs.py`, `scripts/lib/container_logs.py`, `tests/scripts/test_aggregate_native_logs.py`

`scripts/analyze_playbook_principles.py` は、`gh` で取得した `main` への merge 済み PR と、同じリポジトリの `logs/` の2つのログから、原則ごとの判断を変えた回数と、Playbook ごとの PR 数・手戻り率・ミス件数・停止件数を JSON で出力する（issue #651）。

- **保存しない**: PR 履歴が長期の記録なので、集計結果を保存せず毎回計算し直す。
- **手戻り**: PR の作成より後の commit がある PR とする。レビュー指摘と CI 失敗のどちらの修正も含めるためである。
- **複数の Playbook**: 使った Playbook それぞれに、PR・手戻り・ミス・停止を1件ずつ数え、選んだ理由を `uses` に出す。そのため、Playbook 別の件数の合計は PR 数を超えることがある。
- **旧形式の記録**: Playbook を1つだけ書く旧形式（``Playbook: `<name>` ``）も読み、理由は `null` にする。merge 済みの PR 本文は書き換えないためである。新旧の混在、空の一覧、重複、理由の欠落は形式不正とする。
- **記録の状態**: 記録なし・形式不正・有効を区別し、記録のない PR を「該当なし」に数えない。現在のファイルにない名前は、記録を無効にせず別に報告する。Playbook や原則を削除しても、過去の記録を失わないためである。
- **ログの紐付け**: `issue_pr` の PR 番号、なければ PR タイトルの issue 番号で探し、1件に定まらない場合は推測せず「紐付け不能」に数える。
- **複数リポジトリ**: `--repo` 指定時は `owner/name#N` で PR を識別し、全体と `by_repo` に同じ集計規則を適用する。
- **ログの取得元**: `--repo` がなければローカルの `logs/`（`--logs-dir` で変更可）、あれば各リポジトリのデフォルトブランチから読む（issue #708）。ログの項目は所属リポジトリを持ち、同じリポジトリの PR にだけ紐付く。`owner/name#N` は他のリポジトリへの参照として、紐付けに使わない。`--repo` と `--logs-dir` は併用できない。
- **ログがないリポジトリ**: GraphQL の応答が `null` の場合だけ「ファイルなし」とし、通信や認証の失敗と区別する。ないログの集計は0ではなく `null` にする。片方だけある場合は、ある方を集計する。全体の件数はログがあるリポジトリの合計で、除いたリポジトリを `missing_logs` に出す。
- **仕組み化候補**: 期間内のミスのうち `status` が `open` のものだけを `category` 別に数える。全体では、リポジトリをまたいで数える。2件以上のカテゴリを件数降順、同数ならカテゴリ名順で `mechanize_candidates` に出す。該当なしは空配列。
- **後続 PR の候補**: `fix`・`test` の PR と、docs 以外の変更が原則・Playbook だけの PR について、同じリポジトリで `--window-hours`（既定72）以内に先に merge され、同じファイルを変更した PR を `followup_candidates` に出す（issue #678）。自己申告の記録に残らない手戻りを見つけるためである。`docs/` と `README.md` は `/docs-sync` がほぼ毎回変更するため、それだけの重なりは `docs_only_origins` に分ける。変更ファイルはページ分割に対応する REST API から並列で取得する。
- **失敗**: リポジトリ形式不正、`gh` の失敗・不正応答、各リポジトリの取得上限到達、ログの切り詰めや形式不正では、部分的な数字を出さず終了コード1で終える。

根拠: `scripts/analyze_playbook_principles.py:1-620`, `tests/scripts/test_analyze_playbook_principles.py`

`scripts/analyze_worker_friction.py` は、`container-worker.sh` の実行ログからコンテナ worker の結果と所要時間を、Claude Code・Codex CLI・Antigravity CLI の native log から `--no-container` の依頼を数え、JSON で出力する（issue #678, #709）。読み取り専用で、結果を保存しない。

- **worker の実行**: 実行ログだけを数える。親 agent の会話ログにある実行は数えないため、二重に計上されない。実行ログの導入前の実行は対象外である。
- **境界での検証**: 1行ごとに形式を検証する。形式の合わない記録は、結果を推測せず `invalid_records` に数える。ログがない場合は、0件と区別するため `worker_log.status` を `missing` にする。
- **集計の軸**: 全体・worker agent・リポジトリ・サブコマンドに同じ集計を適用する。worker を速く見せないよう、所要時間から起動前の終了を除く。
- **失敗後の `--no-container`**: 実行ログの `parent_session` と、会話ログのセッション ID を照合する。Codex CLI は thread ID のハッシュを使う。Antigravity CLI は会話ログから toolkit のセッション ID が分からないため、`null` とする。
- **期間**: `--since` は UTC の日付で、worker の実行と `--no-container` の依頼の両方に効く。時刻のない依頼は `undated` に数える。
- **本文の非出力**: プロンプト・コマンド・出力の本文は、秘密情報を含みうるため出力しない。

根拠: `scripts/analyze_worker_friction.py`, `tests/scripts/test_analyze_worker_friction.py`

`components/scripts/verify-session-approved.sh [verify|release|amend]` は `/task` が承認後に呼ぶ Phase 1 ガード用 verifier である（issue #516, #550, #583, #668）。`${SESSION_TMP_DIR}/work-dir.txt` が存在する場合はその対象ディレクトリを `REPO_ROOT` として検証する（セッション状態自体は呼び出し元のセッション領域に保持し、不正な `work-dir.txt` は exit 2）。承認範囲ブロック（`approved-scope.txt`）を検証し（未知カテゴリ・相対パス・glob・`..`・`.git`・リポジトリ外・余剰/欠落を拒否）、初回 `verify` で `session-approved` が未作成なら検証済み `approved-scope.txt` から原子的に生成する（既存時は照合し改ざんを拒否）。通過時に `tool:git_write` が無ければ追記し、`approved_sha256` と `scope_sha256` を束縛した検証マーカーを書く。NG は `NG:`（exit 1）、STOP は `STOP:`（exit 3、3回連続 NG・承認範囲ブロック不正・`release` 後の再 verify）、環境不備は exit 2。通過時には配送先スナップショット（GitHub の対象 repository・base branch・解決後の fetch/push URL（資格情報除去）・push 関連設定・サブモジュールの有無。push はタグを送らず、`main` の取得でタグが増え得るため、タグは含めない）も `session-approved.verified.delivery-snapshot` に read-only で固定する（承認範囲ブロックの sha256 に束縛、mode 0600、未解決項目は `unresolved`、issue #517）。`release` はマーカーのみ外して `.released` を残し（スナップショット維持）、`amend` はユーザー再承認後に `approved-scope.txt` から再生成・再検証し `.amend-log` に記録する。`components/scripts/check-delivery-snapshot.sh` は `--emit` および検証時に `${SESSION_TMP_DIR}/work-dir.txt` を解決して対象 worktree の状態と `working_branch` を比較し、`/git-pr` の push 直前（連続する push・PR 作成をまとめて検証）と Phase 3 の修正 push 直前に現在値と不一致・スナップショットなし・scope 不一致・未解決なら再承認を求めずキー名だけを出して停止（exit 3）する。`install.sh` は他の workflow scripts と同様に `.claude/scripts/`・`.codex/scripts/` へ symlink する。

根拠: `components/scripts/verify-session-approved.sh:1-284`, `components/scripts/check-delivery-snapshot.sh:1-194`, issue #583, issue #668

`components/scripts/link-worktree-untracked.sh` は `components/commands/work-multi.md` から呼ばれる lazy linker である。`${SESSION_TMP_DIR}/work-dir.txt` がある場合はその worktree を対象とする（不正値は exit 2、issue #668）。`prepare <source>` は source worktree と空 manifest を session tmp directory に記録する。`link-toolkit` は `.claude`・`.codex` を元リポジトリから worktree へリンクして manifest に記録する（既存の非 symlink ディレクトリは上書きせずスキップ、source の `.claude` 配下では拒否）。`check-toolkit <claude|codex|agy>...` は、指定した agent のディレクトリ（`claude` は `.claude`、`codex`・`agy` は `.codex`）に worker の必須資産（`REQUIRED_ASSETS`）が揃っているかを検査する（issue #719）。リンク切れも不足とみなし、不足資産、原因（source の導入不足、実ディレクトリとその追跡ファイル、未リンク）、対処を stderr に出す。ファイルは変更しない。終了コードは、揃っていれば 0、不足は 1、未知の agent は 2。`link <relative-path>` は `.git`・`.claude`・absolute path・parent traversal を拒否し、source 側が `??`/`!!` として報告する path だけを target worktree に link する。同じ source target は冪等に扱い、成功した path は manifest に一度だけ記録する。`unlink` は manifest に記録された自己作成シンボリックリンク（リンク先が source 配下と一致するもののみ）を worktree から外し、`/work` Phase 3 で `--force` なしの `git worktree remove` を成功させる。`components/scripts/worktree-status.sh` は `work-dir.txt` と git の linked worktree 判定（`--git-dir` と `--git-common-dir` の比較、レガシー `.claude/worktrees/` フォールバック付き）およびこの manifest を使い、`git status --porcelain -z` の未追跡項目（`??`）から記録済みのパスとその親ディレクトリの集約表示だけを除外する。追跡中の変更は保持する。Git が無視するファイルは manifest への記録にかかわらず表示されず、通常の worktree 削除時にその中のローカルファイルも消える。

根拠: `components/scripts/link-worktree-untracked.sh:1-319`, `components/scripts/worktree-status.sh:1-97`

## VitePress Site and CI

`site/package.json` は `docs:dev`, `docs:build`, `docs:preview` を定義する。dependencies は `@fortawesome/fontawesome-free`、devDependencies は `vitepress`。lock file では `@fortawesome/fontawesome-free` 6.7.2 と `vitepress` 1.6.4 が解決される。

`site/.vitepress/config.mts` は VitePress の `locales` オプションで多言語対応（i18n）を定義する。`root`（英語 / en-US）、`ja`（日本語 / ja-JP）、`zh`（中国語簡体字 / zh-CN）の 3 ロケールを持ち、各ロケールに nav・sidebar・footer を個別に定義する。コンテンツは `site/`（英語）、`site/ja/`（日本語）、`site/zh/`（中国語）に配置される。日本語版の concept・policy・specification ページは `docs/L0_concept/` および `docs/L3_implementation/specification_summary.md` を `@include` で参照する。

3言語のトップページは Skill・Hook・Scripts・Template の4区分からガイドに案内し、Claude Code と Codex CLI への対応および `/work` の流れを紹介する。

`.github/workflows/deploy.yml` は main push と `workflow_dispatch` を trigger とし、Node.js 24 と `site/` の npm 依存を準備し、`bash tests/run-ci.sh site-build` でビルドして、`site/.vitepress/dist` を GitHub Pages に deploy する。`.github/workflows/test.yml` の `site-build` は pull request で同じビルドを検証する。同 workflow の `ci-gate` は、pull request で他の全ジョブの結果を1つの check にまとめる。`tests/run-ci.sh` はスクリプトの引数で CI の検証グループを選び、引数なしなら、Docker が必要な `docker-integration` を除く全グループをローカルで検証する。

根拠: `site/package.json:1-15`, `site/package-lock.json:765-766`, `site/package-lock.json:2486-2487`, `site/.vitepress/config.mts:1-183`, `.github/workflows/deploy.yml:1-52`、`tests/run-ci.sh:1-82`
