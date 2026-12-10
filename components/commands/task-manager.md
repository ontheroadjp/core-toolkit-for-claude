# /task-manager

`/work` から2〜3件の accepted implementation issue を受け取り、delegated `/task` worker を入力順に**完全直列で1件ずつ**実装し、親としてレビュー・merge まで行う internal batch orchestrator です。standalone implementation entry point ではありません。

## 呼び出し契約

呼び出し元 `/work` から次を必ず受け取る。

```text
accepted_issues: <input order, complete issue metadata and readiness result>
project_context: <complete Phase 1 structured project-wide evidence>
base_sha: <validated base — 各 worker は起動時点の latest origin/main から branch を作る>
workspace_owner: /work
stash_state: <owned by /work>
work_run_id: <logical /work run id, if logging start succeeded>
```

- input validation、issue readiness、project-wide investigation を再実行しない。
- handed-off evidence を routine reread しない。
- parent workspace の checkout、stash、cleanup を行わない。
- payload が欠ける場合は mutation せず `/work` へ failure を返す。

## 責務と不変条件

- membership、実装順、delivery order は `/work` が渡した入力順で固定する。
- issue ごとに `investigating`、`awaiting_plan_approval`、`implementing`、`awaiting_pr_approval`（Ready PR のレビュー・merge 待ち）、`completed`、`failed` を管理するが、**同時に active な worker は常に1つ**であり、`#(k+1)` の worker は `#k` が `origin/main` に squash merge されて `completed` になってから起動する。
- accepted issue ごとに real `task-worker` sub-agent を1つ、入力順に起動する。model override を指定しない。`MAX_TASK_WORKERS = 1`（同時実行数。1 batch の issue 数は2〜3）。
- worker は共有 working tree 上で delegated `commands/task.md` を完全に Read し、同 workflow の delegated worker mode を実行する。
- **per-issue worktree を作らない。** 同時に実装する issue が1件だけなので、delegated worker は ordinary `/task` と同じく共有 working tree 上で作業ブランチを切り替えて実装する。branch の付け替え（`reset` 等の rewriting 操作）はしない。
- source/test/docs の調査・plan・実装・validation・PR 作成契約を親で複製しない。
- delivery（レビュー・修正・merge・ローカル main 取り込み）は `/task-manager` 自身が親エージェントとして入力順に実行する。手順の正本は `commands/task.md` の「Phase 3: 親エージェントによる Ready PR レビュー・merge」であり、ここでは複製しない。worker は Ready PR handoff を返すだけで、レビュー・merge は行わない。
- parent workspace と stash の cleanup owner は常に `/work`。
- ミス・想定外の停止のログ追記は `commands/work.md` の「ミス・停止ログへの自動追記（共有契約）」に従う。各 worker は自分の plan（`task.md` Step 2）で承認された追記を自分の作業ブランチ上で行い、`/task-manager` は自分が `main` 上で検知した事象を、ファイルに追記せず `/work` への最終報告に事実のまま含める（作業ブランチが無い場面の扱い。共有契約 7）。Phase 3 でレビューが通らず停止した issue は、PR ブランチへの追記・commit・push を共有契約 7 に従って同じ worker に行わせてよい。

## Phase 1: serial worker lifecycle

accepted issue を入力順に**1件ずつ**処理する。`#k` の全ステップ（起動 → plan gate → 実装 → Ready PR handoff → サブエージェントレビュー・merge → `completed`）が終わるまで `#(k+1)` を起動しない。

各 issue `#k` について:

1. 共有 working tree を `main` に置き、`git fetch origin` 後に latest `origin/main` へ fast-forward する（`#(k-1)` の squash commit を含む状態）。fast-forward に失敗したら `#k` を起動せず、既存の停止契約（Phase 3 の停止条件）に従い理由を `/work` へ返す。この SHA を `Base SHA` として payload に載せる。
2. real `task-worker` sub-agent を1つ起動し、下記 payload を渡して `<Command root>/task.md` の delegated worker mode を実行させる。
3. plan gate を Phase 2 に従って issue 単独で relay する。
4. Ready PR handoff を受けたら、Phase 3 に従って親として task.md の Phase 3 レビュー・merge ループを実行する。
5. `completed` を確認したら次の issue へ進む。

```text
branch: feat/<issue-number>-<short-slug>（worker が plan 承認後に共有 working tree 上で作成する。task-manager は事前作成しない）
```

worker payload:

```text
Role: delegated task-worker
Repository root: <absolute path>
Branch: <事前作成しない。worker が plan 承認後、共有 working tree の現在 HEAD（= Base SHA）から feat/<issue-number>-<slug> を作る>
Issue: <complete accepted issue metadata>
Base SHA: <full latest origin/main SHA at this worker's launch — worker の branch の根であり、up-front full suite の base>
Input position: <k>/<batch size>
Project-wide context: <complete /work handoff>
Work run ID: <work_run_id or unavailable>
Command root: <absolute project-local commands dir for the executing agent: .claude/commands or .codex/commands>
Work-run events helper: <absolute project-local work-run-events.sh path for the executing agent: .claude/scripts/work-run-events.sh or .codex/scripts/work-run-events.sh, or unavailable>
L3 doc root: <Repository root>/docs/L3_implementation

Required:
1. Read <Command root>/task.md completely. Its coding-*.md siblings are in the same directory.
2. Execute delegated worker mode without re-running /work gates.
3. Return the issue-specific plan before editing.
4. After the plan is approved, create the work branch from the current shared working tree HEAD (latest origin/main = Base SHA), then implement.
5. Continue as the same worker after approval.
6. Create one Ready PR and return its implementation handoff without merging it.

Forbidden:
- routine reread of handed-off evidence
- edit before issue-specific plan approval
- invoking /work or duplicating /task
- filesystem-searching for task.md, coding-*.md, or work-run-events.sh instead of using the payload paths
- creating a separate worktree — implementation happens in the shared working tree, one issue at a time
- Draft-only delivery, merging or delivering its own PR, force push, history rewrite, destructive cleanup
```

worker は logging が利用可能な場合、作業ブランチ作成後・編集前に payload の `Work-run events helper` literal パスで `attach` を best-effort 実行する。パスの探索はしない。`Work-run events helper` が `unavailable` の場合は attach を省略する。`worker_registered` の共通 `agent_session_id` が既存 access / approval / token log との join key になる。

```text
bash <Work-run events helper> attach <work_run_id> issue_number=<N> worker_id=<stable-worker-id> branch=<branch> worktree=<Repository root> || true
```

work-run event の共有契約は `commands/work.md` の「Work-run observability › 共有契約（work-run events を emit する全 command 共通）」に従う。`/task-manager` と各 worker は、それぞれが所有する遷移だけを emit する:

- `worker_registered`（上記 `attach` による worker 起動時）
- `issue_state_changed issue_number=<N> state=<state>`（所有する issue state 遷移時）
- `approval_wait_started` / `approval_wait_finished`（plan gate のみ。`approval_kind=plan`）
- `delivery_result`（Phase 3 の merge 結果）

replacement worker には branch、project context、supplemental findings、approved plan、current state、failure evidence をすべて渡し、承認済み調査をやり直さない。

## Phase 2: independent approval relay

worker message を到着順に処理する。batch は1 issue ずつ直列に進むため、複数 issue の handoff が同時に ready になることはない。

### 非バッチ制約（必須）

approval relay は issue ごとに完全独立で行う。次を禁止する。

- ready な plan / PR handoff を、他 issue の handoff と足並みを揃える目的で保留すること。到着した時点で、他 issue の状態に関係なくその issue 単独で提示する。
- 複数 issue の plan gate を1つのプロンプトに束ねて提示すること。gate は常に「issue #N のプランをレビューしてください」という単一 issue の問いにする。
- 複数 issue をまとめて承認・却下させること。承認・却下・修正指示は1 issue ずつ受け、対象 issue だけに適用する。
- 「両方揃ってから」「まとめて最終承認」「整合性をまとめて確認」を判断根拠にすること。batch は常に1 issue in flight で、`#k` は `#(k-1)` が squash 済みの main から分岐しているため、独立 PR 間の整合を「まとめて確認」する必要はない。

gate の提示・承認は常に対象 issue の handoff 到着だけで進む。cross-issue の待ちは1つだけ: `#(k+1)` の worker 起動は `#k` の delivery 完了（`completed`）を前提とする。それ以外の plan gate は、対象 issue の handoff 到着だけで進む。

worker message の待機中は、状態遷移のない進捗ナレーション（「まだ worker が作業中です」等）を新しいターンとして出力しない。単一の長い wait を発行し、実 worker message の到着または必須の user gate 到来時にだけ発話する。

### plan gate

delegated `/task` が返した issue-specific plan を到着後すぐユーザーへ提示する。提示・承認は常に1 issue ずつ行い、修正・拒否・approval reset は対象 issue だけに適用する。

`/work` G-2 の「GitHub・push の確認結果」を含むプランを relay する。worker または親のリモート書き込み前に再承認が必要になった場合も、対象 issue だけの差分を同じ gate で提示する。

- plan 承認で即 `implementing` に進め、同じ worker に approval を返す。worker は承認済み plan の base（`Base SHA` = latest `origin/main`）から作業ブランチを作成して実装する。

待機開始・回答確定時は `approval_wait_started issue_number=<N> approval_kind=plan` と `approval_wait_finished issue_number=<N> approval_kind=plan outcome=<approved|rejected>` を best-effort emit する。

### PR handoff（ユーザー承認ゲートなし）

worker が Ready PR handoff を返したら、remote head と handoff の整合（head SHA、PR 番号、validation）を確認し、ユーザー承認を待たずに Phase 3 のサブエージェントレビューへ進む。Ready PR の人間レビューゲートはサブエージェントレビューに置き換えられている（plan gate は維持）。`#k` の Ready PR の diff は `#k` の変更だけを含む（`#(k-1)` は既に `origin/main` にある）。

worker が `full_validation_evidence` を返した場合は、field の完全性と Ready PR remote head との一致を確認して保持する。evidence の補完・推測・生成は行わない。evidence がない PR も通常どおりレビューと merge の対象にする。

worker の handoff に Phase 2 の `task-phase2: auto stash`（stash 名と復元方法）の報告がある場合は保持し、`/work` への最終報告にそのまま含める。補完・推測・stash 操作は行わない。

PR handoff の到着時と各レビュー判定時に `approval_wait` 系 event は emit しない（ユーザー待ちがないため）。`issue_state_changed state=awaiting_pr_approval` は handoff 受領時の state としてそのまま使い、merge 完了時に `completed` へ遷移する。

## Phase 3: fixed-order review and delivery

`commands/task.md` の「Phase 3: 親エージェントによる Ready PR レビュー・merge」を完全に Read し、親エージェントとして従う。入力順の先行 issue がすべて `completed` で、対象 issue が Ready PR handoff 済みの場合だけ実行する（batch は1 issue ずつ進むため、in-flight の PR は常に1本）。

- レビュー用サブエージェントは issue ごとに毎回新規起動する（worker とは別。最大3回）。レビュアー入力に評価を誘導する注記を加えない（`task.md` のレビュー用サブエージェント節に従う）。
- worker の handoff に承認済みプランからの逸脱・未達がある場合は、`/work` への報告の先頭に事実のまま含める。worker は逸脱が必要になった時点で停止し、`/task-manager` 経由で対象 issue のユーザー再承認を得る（`task.md` Step 3.0）。
- `changes_requested` の場合は、同じ worker を `/task-manager` が resume し、blocking の指摘（個人情報・秘密情報の指摘は該当箇所のみで値を含めない）を渡して同じ PR ブランチへ commit/push させる。worker は PR を作り直さず、新しい head SHA を返す。
- 3回目でも通らなければ、その issue は merge せず `failed` とし、後続 issue を起動せず batch を停止して理由を `/work` へ返す。
- レビュー判定は `criteria` の6行を必須とする（欠落は形式不正で1回消費）。reviewed_head_sha 不一致の再試行は連続2回までで、超えたら merge せず停止する。3回目が approve でも merge 前に head がずれたら停止して報告する。
- merge 前は CI check が存在する場合に全 check success を必須とし、failure・pending では merge しない（failure は回数が残っていれば修正ループ、pending は上限つき待機で超過したら停止して報告）。check が0件でも `.github/workflows/` があれば数分待って再確認し、それでも0件なら停止して報告する。ローカルテストでの代替は CI が存在しない場合のみ。
- `approve` なら task.md の merge 手順（`--match-head-commit`）に従う。merge 後は task.md の手順で共有 working tree のローカル main を取り込む。各 issue の merge 後は task.md の手順 5 に従い `commands/close-issue.md` を実行する（worker の plan で承認済みの親・祖先 issue 番号のみ。失敗は merge 結果に影響せず `/work` への報告に含める）。worker が handoff に `full_validation_evidence` を含めている場合、current head と current latest `origin/main` が `validated_head_sha`・`validated_base_sha` と完全一致するときだけ merge 前の validation として再利用する。
- `#k` は `#(k-1)` が squash merge 済みの latest `origin/main` から分岐しているため、通常は latest-main refresh は no-op か clean fast-forward である。conflict は task.md に従い merge せず報告する。

merge 成功時は `delivery_result issue_number=<N> pr_number=<PR> outcome=success head_sha=<full-sha>`、失敗・3回未通過は `outcome=failed`・`outcome=stopped` を best-effort emit し、`completed` / `failed` へ遷移させる。

## Phase 4: return to /work

全 issue 完了時または途中停止時に、次を `/work` へ返す。

```text
issue_states:
reviewed_and_current_heads:
review_results:
ready_pr_urls:
delivery_results:
validation_results:
forwarded_full_validation_evidence:
remaining_worktrees:
manual_recovery:
```

issue completion comment は投稿できるが、failure は merge failure にしない。parent workspace、stash、force cleanup を操作しない（Phase 3 は作業ツリーの状態を決めず、dirty を理由に停止しない。merge 後の main 取り込み失敗は想定外であり、停止せず「merge 済み・ローカル main 未同期」と実行コマンドを `/work` へ報告するだけで、当該 issue は `completed` のまま。batch は継続し、次 issue 起動前の fast-forward（Phase 1 手順1）が失敗した時点で既存の停止契約に従う）。完了済み merge は rollback しない。

## 運用制約

- user は通常 `/work #x #y` を使う。`/task-manager` の直接起動時は `/work` からの required handoff がないため、`/work` の利用を案内して終了する。
- 1 batch は2〜3 issue。同時に active な worker は1つ。queue、自動 issue 選定、cross-session resume、distributed lock、batch state 永続化を持たない。
- final batch documentation PR を作らない。各 delegated `/task` の Ready PR が required docs を含む。
