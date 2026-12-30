# Operation Model

## Invocation authority

workflow の開始権限は user-controlled workflow、internal workflow / stage、supporting capability の三種類で扱う。前者はユーザーの明示的な開始意図を必要とし、後二者は active workflow の定義に従ってのみ用いる。このほか、`/how` と `/why` は状態を変えない read-only の調査で、`/work` を通さず質問に応じて使える。Codex skill はこの区別を変えない。対応する command specification を Source of Truth として読み、その workflow を再解釈せず実行する adapter である。

この区別により、agent は固定された workflow の内部で十分に判断できる一方、方向性の決定、未承認の実装開始、required gate の省略を自律的に行わない。

根拠: `components/skills/work/SKILL.md:1-30`, `components/skills/task/SKILL.md:1-28`, `components/skills/mtg/SKILL.md:1-28`, `components/commands/work.md:71-122`, `components/commands/mtg.md:1-14`

## 通常作業フローとルーティング

`/mtg` は `agenda` label 付き issue の対話専用である。実装は単一・複数（1〜3 件）とも `/work` から開始する（並行セッション向け隔離 worktree 入口は `/work-multi`、open issue の候補から選んで実装する入口は `/work-multi-auto`）。`/work` は入力全体を mutation 前に atomic read-only preflight で検証し、project-wide context を一度だけ取得する。

- `agenda` label の単一 issue: Phase 0 で `components/commands/mtg.md` へ委譲し、人間主導の対話を進める。`/new-issue` や close はユーザー明示指示でのみ実行する。
- 全 issue が implementation-ready の場合:
  - 既定（コンテナ実行、`--no-container` なし）の 1〜3 件の issue、または issue 番号のない1件の作業: worker をコンテナ内で動かす `components/commands/task-manager.md` へ委譲する。番号がない場合は、プラン承認後に親が issue を作成する。Docker 未利用などコンテナ実行の前提を満たせない環境ではホストへ自動切り替えせず、`--no-container` の指定を案内して停止する。自明でない作業では、親以外の2つの agent が並行してプランを作り、採用した案の agent が実装する。`--agent claude|codex|agy` を指定すると、その agent が必ずプランを作り、実装も行う。自明な作業の worker は、指定がなければ `claude` である。`/work-multi` で作成した linked worktree でもそのままコンテナ worker を利用できる。
  - `--no-container` 指定時の単一作業: 規模や docs 変更の要否にかかわらず `components/commands/task.md`（通常モード）へ委譲する。issue がなければ、プラン承認後に作成する。
  - `--no-container` 指定時の 2〜3 件の issue: complete project context と workspace/stash ownership を `components/commands/task-manager.md` へ委譲する。

Docker や通常の経路が使えないとき、または toolkit 自体を修理するときは、ユーザーの明示指示で `/work-host #N` を使う。エージェントが自分の判断で選ぶことも、他のコマンドの失敗時に自動で切り替えることもない。

根拠: `components/commands/work.md:71-223`, `components/commands/work-multi.md:1-134`, `components/commands/work-host.md:1-19`

## 各ワークフローの役割

- **mtg flow** (`components/commands/mtg.md`): `agenda` issue を起点に、方向性・フェーズ・スコープ・保留を非線形に検討する。AI は L0 と該当する原則を読み、リスクと代替案を比べてから見解を示す。決定・issue 起案・close は人間が明示的に行う。
- **task flow** (`components/commands/task.md`): `/work` から使う、ordinary/delegated 共通の唯一の実装 workflow。Phase 1 は、作業の種類に合う Playbook と該当する原則（`components/principles/INDEX.md`）に沿って実装・テスト・コード内 Why コメントのみを行い `docs/*`・`README.md` は編集しない。Phase 2 で PR 本文準備 → `/docs-sync` 自動実行 → `/git-pr` による Ready PR 作成を行う。通常モードでは親（トップレベル agent）が Phase 3 で `commands/review-merge.md`（`caller_mode: task`）を最大 3 回呼び出し、指摘や CI 失敗の修正にも該当する原則を適用し、approve 時に squash merge・ローカル `main` 同期・`/close-issue` まで完了する。
- **task-manager flow** (`components/commands/task-manager.md`): `/work` が検証した 2〜3 issue を入力順に完全直列で 1 件ずつ処理する internal orchestrator（`MAX_TASK_WORKERS = 1`）。コンテナ実行では、プランを作る読み取り専用の worker だけを2つまで並行させ、親が `second-opinion` スキルに従って比較・統合する。実装を担当しなかった方の agent が、新しいコンテナと新しい会話で PR をレビューする。各 worker は `origin/main` から共有 working tree 上で作業ブランチを作成し、Ready PR handoff を返す。親の `/task-manager` が `commands/review-merge.md`（`caller_mode: task-manager`）でレビュー・merge を行い、`#k` の merge 完了後に `#(k+1)` を起動する。
- **docs-sync flow** (`components/commands/docs-sync.md`): 単方向投影モデル（`implementation code -> docs/`）に従い `git diff main...HEAD` を事実として `docs/*`・`docs/.ai/repo.profile.json`・`README.md` の最小更新・孤立 doc 整理・`docs/.ai/l0_candidates.md` の整理を行う。`/task` から常に呼ばれ、更新不要と判断した場合は変更も commit もせず終了する。HARD STOP 時は `/init-docs` documentation-only mode を自動実行する。`docs/L0_concept/` には書き込まない。
- **init-docs flow** (`components/commands/init-docs.md`): repo 再観測・local tooling 観測・repo profile 生成・L1〜L3 docs 再構築・整合性検証・README 検証・`AGENTS.md` 更新を行う。既存 `docs/L0_concept/` は変更しない。standalone mode はユーザー確認後に commit・Ready PR・squash merge・ローカル `main` 取り込みまで実施し、documentation-only mode は Phase 6 で制御を返す。
- **concept-maker flow** (`components/commands/concept-maker.md`): `docs/.ai/l0_candidates.md` の L0 昇格候補をユーザーとの対話・明示承認を経て `docs/L0_concept/` へ追記する唯一の経路（初回作成を除く）。文言の承認後は、差分を機械的に確認して PR 経由で merge する。
- **how / why** (`components/commands/how.md`, `components/commands/why.md`): `/how` は仕組みと置き場所を実コードから解説し、`/why` は設計の理由を commit・PR などの記録から答える。どちらも read-only で、変更が必要になれば `/work` を案内する。
- **triage-issues flow** (`components/commands/triage-issues.md`): open issue を現在のコードと docs に照合し、着手できるものを優先度と `blocked_by` の順に最大5件示す。不要と判断した issue は、根拠を付けて別枠のクローズ候補として示し、「OK」または番号で承認されたものだけをクローズする。単体実行では実装しない。
- **work-multi-auto flow** (`components/commands/work-multi-auto.md`): `/triage-issues` を呼び、提示された候補からユーザーが選んだ1〜3件を `/work-multi`（`--no-worktree` では `/work`）へ渡して終了する。プランの承認は、これとは別に issue ごとに行う。着手前に止まったバッチは片付けて選択済みの残りを続け、エラーでは何も削除せず全体を止める。
- **work-host flow** (`components/commands/work-host.md`): issue 1件を、適格性の確認、プラン承認、実装・関連テスト、`/docs-sync`、`/git-pr`、新しいコンテキストのサブエージェントによる独立レビュー（最大3回）、CI・merge・close まで、現在の checkout で完了する。worktree の作成、agent の選択、プランの比較はしない。承認・配送先の照合・`ci-gate`・ログ記録は通常経路と同じスクリプトを使い、開始時に toolkit の `origin/main` から取り出した版で動かす。
- **review-merge / close-issue** (`components/commands/review-merge.md`, `components/commands/close-issue.md`): 単発 read-only PR レビュー（プランを作り実装を担当しなかった agent、なければ `agy` を、既定では読み取り専用のコンテナで動かし、使えなければ対処を案内して停止する。`--no-container` ではホストで `agy` を動かし、使えなければサブエージェントが担当する。該当する原則はレビュアーが差分から独立に選ぶ）、レビュー結果の PR コメント投稿と次のレビューへの共有、CI 待機・squash merge・ローカル `main` 同期・merge 済みブランチ削除の共通手順、`/close-issue` 呼び出しの正本。merge のスクリプトは toolkit の `origin/main` から取り出して実行する。`/concept-maker` も同じ手順を使う。

根拠: `components/commands/*.md`, `docs/L3_implementation/specification_summary.md`

## プラン承認の見え方

`/task`・`/task-manager` は、承認時に変更前後の要約、使用する Playbook、適用した原則ごとに変えた判断、タスクリスト、質問1つを見せる。ユーザーの判断や作業、取り消せない影響がある場合だけ1〜2行を加える。詳細な内部プランは保持し、ユーザーが求めれば全文を表示する。`trivial.md` を使う場合は内部プランの記載が短くなるが、承認は同じく必要で、ユーザーはより詳しい Playbook を求められる。要約への承認は内部プラン全体に及び、方法・範囲・完了条件を変える場合は再承認を求める。

2つの agent がプランを作った場合も、見せるのは統合した1つのプランの要約だけである。どの案を採用したかは PR 本文に残る。

上流の制約により範囲内の実装が回避策にしかならない場合は、質問が「中断して上流を先に直すか、範囲内の案で進めるか」に変わる。中断を選ぶと、何も変更せずに終了する。範囲内の案を選ぶと、merge までの承認になる。

根拠: `components/commands/task.md:165-259`, `components/skills/second-opinion/SKILL.md`

## State continuity の現状

branch、Issue、commit、PR、session temp artifacts は、作業状態を後続の人間または agent が確認するための durable artifacts である。これらを束ねる checkpoint format、cross-session resume protocol、自動 restart、background monitor は現行 workflow に存在せず、`/task-manager` も batch state の永続化・cross-session resume を対象外としている。`/work-host` は、issue の作業ブランチ上で再実行すると、ブランチと PR の状態から続ける位置を決める。承認記録と承認済みプランが同じ会話に残っていなければ、承認を取り直す。

根拠: `components/commands/work.md:176-223`, `components/commands/task-manager.md:226-230`, `components/commands/work-host.md:171-184`

## インストール・ローカル開発コマンド

コマンドの機械可読な正本は `docs/.ai/repo.profile.json:commands` にある。主な運用入口は次のとおり。

- インストール: `./install.sh`（project-local 両 agent）、`./install_global.sh`（global status line）
- VitePress サイト: `cd site && npm ci`、`cd site && npm run docs:dev`、`cd site && npm run docs:build`、`cd site && npm run docs:preview`（npm 実行前に `node --version`・`npm --version` を確認）
- テスト・CI 検証: `bash tests/run-ci.sh`（詳細: `docs/L2_development/test.md`、`docs/L2_development/cicd.md`）
- Python ログ集計: `python3 scripts/aggregate_native_logs.py`（詳細: `docs/L2_development/scripts/guides/python_scripts.md`）
- コンテナ worker の実行の集計: `python3 scripts/analyze_worker_friction.py`（詳細: 同上）
- Playbook と原則の見直し: `principle-improvement` スキル（集計だけなら `python3 scripts/analyze_playbook_principles.py`）

根拠: `docs/.ai/repo.profile.json:commands`, `install.sh`, `install_global.sh`, `site/package.json:4-8`, `tests/run-ci.sh:1-81`

## Slack 通知・tmux ステータス表示の運用設定

コンテナで作業するときも、Slack 通知はホスト側の親エージェントが送る。通知用のトークンはホスト側にだけ配置すればよい。

- **Slack 通知 (`components/hooks/notify-slack.sh`)**: 同一マシンで notify-server を起動し、共有トークンを `${XDG_CONFIG_HOME:-$HOME/.config}/notify-server/token` に配置する。既定送信先は `http://127.0.0.1:8787/notify`（ポート変更時は `NOTIFY_PORT` を設定）。ペイン詳細 URL を末尾に付与する場合は `TMUX_DASHBOARD_BASE_URL`（認証情報・クエリ・フラグメントなし）をエクスポートする。
- **tmux ステータス表示 (`components/hooks/tmux-agent-status.sh`)**: `install.sh` が各 hook イベントへ自動登録する（Claude Code の `Notification` は `idle_prompt` を除外）。手動実行の例:
  ```bash
  bash .claude/hooks/tmux-agent-status.sh ✅
  bash .codex/hooks/tmux-agent-status.sh ✅
  ```

根拠: `components/hooks/notify-slack.sh`, `components/hooks/tmux-agent-status.sh`, `install.sh`

## AI 運用ログ

AI のミス記録とワークフロー停止記録は、リポジトリルート直下の `logs/log_ai_mistakes.md` と `logs/log_workflow_stops.md` に AI が自動追記する（人間は閲覧専用）。契約の正本は `components/commands/work.md` の「ミス・停止ログへの自動追記（共有契約）」にある。

記録は、起きた時点で `pending-log.sh` が共有 Git ディレクトリに保存し、次の作業ブランチがログへ取り込む。追記のための `/work` や PR を手動で実行する必要はない。無関係な PR に過去の別作業の記録が入ることがあり、その場合は PR 本文に明記される。発生元は各記録の `issue_pr:` で分かる。

根拠: `components/commands/work.md:15-37`, `components/scripts/pending-log.sh`, `.gitignore:9-13`
