# ワークフロー停止記録

## 目的

ワークフローが最後まで完了せず途中で停止した場合に、停止した場所とその理由を記録する。ある程度溜まった時点で内容を分析し、不要な停止を減らす方向で skill / command / hook を改善するための一次データとして使う。

## 運用ルール

- 末尾に追記するだけにする。既存エントリは編集も削除もしない。例外は、スクリプトによる2つの更新だけである。失敗を直す issue の実装者が、対策と同じ PR で行う `status` の更新と、`issue_pr` への番号の補完である。
- エントリは、発生した PR とは別の後続 PR に自動で合流することがある。発生元の作業は、差分の PR ではなく各エントリの `issue_pr:` で識別する。
- ファイルを増やさない。このファイル 1 つに追記し続ける。
- 観測した事実だけを書く。憶測は書かない。
- 個人情報、秘密情報、ユーザー固有の絶対パス・ホームディレクトリ名は書かない。
- 書き込むのは AI だけで、人間は読むだけにする。AI は `/work` の実行中に、常設規則に従って自動で追記する。追記の契約の正本は `commands/work.md` の「ミス・停止ログへの自動追記（共有契約）」。
- 追記は `pending-log.sh` で行い、このファイルへ直接は書かない。雛形の「（まだありません…）」行は、最初の追記時にスクリプトが削除する。

## 記録対象

- 記録する: 想定外の停止、失敗による停止、不要だった確認・承認要求。
- 記録しない: 設計どおりの承認待ち（plan 承認、merge 承認など）、正常な完了。
- AI のミスそのものは `log_ai_mistakes.md` に記録する。停止の原因がミスだった場合は両方に記録し、互いの見出しを参照する。

## エントリ形式

1 エントリは 1 つの `###` 見出しとし、下のキーを固定の順序で書く。見出しは `YYYY-MM-DD-NN <一行要約>`（NN は保存時にスクリプトが付ける9桁の番号。以前のエントリでは同日内の連番）。

```text
### YYYY-MM-DD-NN <一行要約>
date:
workflow:         # work / task / task-manager / docs-sync / git-pr / review-merge など
stopped_at:       # command 仕様上の位置。例: task Phase 3 merge 前検証
issue_pr:         # 発生元。#123 / PR #124 | PR #124 | #123（PR 作成前） | none（issue もない）
stop_type:        # 下記の語彙から 1 つ
stop_reason:      # 停止条件と、その根拠になった仕様の箇所
was_necessary:    # yes（安全上必須） | no（回避可能だった） | unclear
could_avoid_by:   # skill_change | hook | doc | none | unknown
avoidance_idea:   # 停止せず進める、または自動回復する具体案。安全なデフォルトがあれば明記
user_action:      # ユーザーが次に取った行動
resumed:          # yes | no | partial
status:           # open | addressed(#issue) | wontfix
```

### stop_type の語彙

- `unnecessary_approval`: 不要だった承認・確認要求
- `preflight_gate`: preflight で停止
- `conflict`: branch / worktree / PR / merge の競合
- `review_limit_exceeded`: レビュー最大回数を超過
- `ci_failure_or_timeout`: CI の失敗または待機の上限超過
- `tool_or_permission_block`: ツールや権限の拒否
- `hook_block`: hook によるブロック
- `spec_ambiguity`: 仕様の曖昧さで判断不能
- `environment_error`: 環境要因のエラー
- `other`: 上記以外

## エントリ

### 2026-12-09-01 session-approved の範囲拡張が hook にブロックされた
date: 2026-12-09
workflow: task
stopped_at: docs-sync Phase 2 後の session-approved 再書き込み
issue_pr: #471
stop_type: hook_block
stop_reason: Step 2 で提示していない新規エントリ（README.md と repository_structure.md）を session-approved に追加しようとして、hook が範囲拡張としてブロックした。根拠は task.md Step 2 の「実行中にスコープを追加しようとすると hook がブロックする」。
was_necessary: unclear
could_avoid_by: skill_change
avoidance_idea: プラン作成時に、docs-sync が更新しがちな索引系ファイル（README.md、repository_structure.md、module_guides 配下）を更新候補として含める。または、スコープ追加時に Step 2 へ戻る手順を task.md に明記する。
user_action: ユーザーは追加の更新を承認した。hook を通す手順は取らず、編集は別経路で適用した（log_ai_mistakes.md の同日 01 を参照）。
resumed: yes
status: open

### 2026-12-12-01 ユーザー承認後の session-approved の範囲拡張が hook に拒否された
date: 2026-12-12
workflow: task
stopped_at: docs-sync Phase 2 の更新対象特定後の session-approved 再書き込み
issue_pr: #545
stop_type: hook_block
stop_reason: 検証マーカーが有効な間、hook は session-approved の内容が既存より広がる書き込みを一律にブロックする。task.md の Step 2 の注記は、ユーザーの許可後に承認範囲ブロックと session-approved を書き直して再検証すると定めているが、hook にこの経路はない。ユーザーは範囲拡張を承認していたが、書き込みは2回とも拒否された。
was_necessary: unclear
could_avoid_by: hook
avoidance_idea: ユーザー承認後の範囲拡張を、検証スクリプト経由で行える手順にする。例: 承認範囲ブロックの更新後に verify-session-approved.sh がマーカーを無効化し、session-approved を未検証扱いで書き直せるようにする。または task.md の Step 2 の注記を、実行できる手順に合わせて修正する（log_ai_mistakes.md の 2026-12-12-05 を参照）。
user_action: ユーザーは、session-approved を迂回せず、範囲内の1ファイルだけを更新して進める選択をした。範囲外の2ファイルは別の /work で後追いする。
resumed: partial
status: open

### 2026-12-15-01 ローカルで CI の依存準備に sudo 認証が必要
date: 2026-12-15
workflow: task
stopped_at: Phase 1 Step 3.2 のローカル検証
issue_pr: #568
stop_type: tool_or_permission_block
stop_reason: task.md はプランに列挙した CI コマンドのローカル実行を求める。CI の rg 導入用 apt-get update と apt-get install は sudo 認証が必要で実行できなかった。ローカルの rg は利用可能だった。
was_necessary: yes
could_avoid_by: skill_change
avoidance_idea: CI の依存準備コマンドには、ローカルで導入済みの依存コマンドの動作確認を用いる条件を定義する。
user_action: ユーザーは導入済みの rg の動作確認で代替する方法を承認した。
resumed: yes
status: open

### 2026-12-26-01 Antigravity CLI のレビューが、許可されないコマンドの拒否により結果なしで終わった
date: 2026-12-26
workflow: review-merge
stopped_at: task Phase 3 の1回目のレビュー（review-merge Step 2）
issue_pr: #599 / PR #608
stop_type: tool_or_permission_block
stop_reason: Antigravity CLI が許可されていないコマンドを実行しようとし、headless mode で拒否され、レビュー結果を返さずに終了した。作業ブランチの完了後に気付いたため、当時は記録していなかった。
was_necessary: no
could_avoid_by: skill_change
avoidance_idea: レビュアーにはファイル読み取りだけを使わせ、コマンドを使わずに判定を返すよう指示する。判定のない出力はサブエージェントへ切り替える。
user_action: なし。仕様どおり新しいサブエージェントがレビューし、PR は承認・merge された。
resumed: yes
status: addressed(#609)

### 2026-12-29-01 配送先の照合が制限環境で不一致
date: 2026-12-29
workflow: git-pr
stopped_at: Step 5 前
issue_pr: #720
stop_type: environment_error
stop_reason: git-pr 前提ゲートで host,repo,base_branch が不一致。接続可能な環境での原因確認では OK。
was_necessary: yes
could_avoid_by: skill_change
avoidance_idea: 配送先の固定と照合を同じ接続環境で行う。
user_action: なし
resumed: no
status: open

### 2026-12-29-02 コミットの Co-Authored-By 行がレビューの観点 6 で指摘され、hold で停止した
date: 2026-12-29
workflow: task-manager
stopped_at: Phase 3 の1回目のレビュー後の指摘の分類
issue_pr: #727 / PR #728
stop_type: other
stop_reason: 作業ブランチの4件のコミットに、メールアドレスを含む `Co-Authored-By` 行があった。観点 6（セキュリティ・プライバシー）の指摘は反証できず、解消には push 済みの履歴の書き換えが必要なため、`hold` として停止した。
was_necessary: yes
could_avoid_by: skill_change
avoidance_idea: `task.md` の「コミットの規則」に、メールアドレスを含む trailer を付けるかどうかを明記し、push 前に確認する。
user_action: 既存のコミットからの行の削除と、force-with-lease による push を承認した。
resumed: yes
status: open

### 2026-12-30-110500464 未公開コミットのメールアドレスを含む trailer と main とのログ競合で push 前に停止
date: 2026-12-30
workflow: task-manager
stopped_at: task-manager container handoff 後・git-pr 前
issue_pr: #735 / PR #736
stop_type: conflict
stop_reason: log_ai_mistakes.md の 2026-12-30-020144177 に記録した trailer が未公開コミットに残り、さらに origin/main とのログの競合を git merge-tree で確認。task Phase 2 以降の異常時規則と履歴の書き換え禁止に従って停止した。
was_necessary: yes
could_avoid_by: hook
avoidance_idea: commit-msg で禁止されている trailer をコミット作成前に検出する。
user_action: なし
resumed: no
status: open

### 2026-12-30-141046073 コマンド名と issue 番号の連結により入力検査で停止
date: 2026-12-30
workflow: work
stopped_at: work Phase 0 P-0
issue_pr: #739 / PR #740
stop_type: preflight_gate
stop_reason: #739/work-multi が P-0 の issue token の形式に一致せず、後続にも #739 があるため入力全体を終了した。
was_necessary: yes
could_avoid_by: none
avoidance_idea: /work-multi #739 を一度だけ指定する。
user_action: 未確認
resumed: no
status: open

### 2026-12-10-172320756 init-docs の公開範囲がレビューを通過しなかった
date: 2026-12-10
workflow: task
stopped_at: task Phase 3 第3回レビュー
issue_pr: #475 / PR #476
stop_type: review_limit_exceeded
stop_reason: task Phase 3 のレビュー上限に到達した。ミス記録「init-docs の push が承認範囲外の設定を引き継いだ」を参照。
was_necessary: yes
could_avoid_by: doc
avoidance_idea: push の送信先と ref を指定し、タグとサブモジュールの同時 push を無効にする。
user_action: なし
resumed: no
status: open

### 2026-12-10-172320887 GitHub 操作範囲の承認がレビューを通過しなかった
date: 2026-12-10
workflow: task
stopped_at: task Phase 3 第3回レビュー
issue_pr: #477 / PR #478
stop_type: review_limit_exceeded
stop_reason: task Phase 3 のレビュー上限に達した。ミス記録「複数 issue の再承認後に中断した操作を再開する手順が欠けた」を参照。
was_necessary: yes
could_avoid_by: doc
avoidance_idea: 初回承認と再承認の状態遷移を明示し、親のリモート操作も承認済みの対象に固定する。
user_action: なし
resumed: no
status: open

### 2026-12-30-082740438 PyYAML 不在で linked worktree 統合テストが中断
date: 2026-12-30
workflow: task
stopped_at: task Phase 1 Step 3 修正前の再現
issue_pr: #741 / PR #743
stop_type: environment_error
stop_reason: test-link-worktree-untracked.sh の install.sh 実行で import yaml が失敗。task のテスト実行規則で依存導入は対象外のため Step 3.0 で停止。
was_necessary: yes
could_avoid_by: unknown
avoidance_idea: CI と同じ PyYAML を worker 環境に用意する。
user_action: 未回答
resumed: no
status: open

### 2026-12-31-220629609 Docker 校正試験中に一時領域のユーザー容量上限に達した
date: 2026-12-31
workflow: task-manager
stopped_at: task Phase 1 Step 3 関連テストの検証
issue_pr: #772 / PR #773
stop_type: environment_error
stop_reason: Docker の8課題校正後、pytest が一時領域へ書き込めず Disk quota exceeded で停止した。task.md Step 3.2 の検証を継続できなかった。
was_necessary: unclear
could_avoid_by: doc
avoidance_idea: 校正時は十分な容量のあるセッション専用 TMPDIR を選ぶ。今回の pytest 出力だけを退避し別の一時領域で再実行した。
user_action: なし
resumed: yes
status: open

### 2027-01-01-130155376 再承認後の実装中に Codex 利用枠の上限で停止
date: 2027-01-01
workflow: task-manager
stopped_at: task Phase 1 Step 3 実装中
issue_pr: #772 / PR #773
stop_type: environment_error
stop_reason: コンテナが利用上限を報告し worker_status が failed で終了した。task-manager.md の失敗と中断の手順に従った。
was_necessary: yes
could_avoid_by: none
avoidance_idea: 再開可能時刻後に同じ worker で中断時の作業を確認して続行する。
user_action: 利用枠の回復時刻後に続行を指示した。
resumed: yes
status: open

### 2027-01-01-144645658 使い捨てリポジトリでの pending-log.sh の試行が main への commit 禁止の hook に止められた
date: 2027-01-01
workflow: task
stopped_at: task Phase 1 Step 2（プラン作成中の試作）
issue_pr: #775 / PR #776
stop_type: hook_block
stop_reason: worker が一時領域に作った使い捨てリポジトリで pending-log.sh の動作を試そうとしたところ、main への commit を禁じる PreToolUse hook がコマンド全体を実行前に止めた。対象は作業リポジトリではなかった。
was_necessary: unclear
could_avoid_by: hook
avoidance_idea: 一時領域の使い捨てリポジトリを hook の対象から外すか、試作では main 以外のブランチ名を使うことを prototype の Playbook に書く
user_action: なし
resumed: partial
status: open

### 2027-01-01-173912760 最小構成の検証コンテナが一時ディレクトリを作成できなかった
date: 2027-01-01
workflow: work
stopped_at: #785 最小構成の実地検証
issue_pr: #785 / PR #787
stop_type: environment_error
stop_reason: セッション一時ディレクトリ内に置いた検証用リポジトリをマウントした際、コンテナ内の一時ディレクトリ作成が Permission denied で終了した。
was_necessary: no
could_avoid_by: doc
avoidance_idea: 検証用の checkout をコンテナの一時領域と異なる階層に配置する。
user_action: none
resumed: yes
status: open

### 2027-01-01-182933898 Codex の利用上限で PR レビューが停止した
date: 2027-01-01
workflow: review-merge
stopped_at: Step 2 コンテナでのレビュー
issue_pr: #785 / PR #787
stop_type: environment_error
stop_reason: Codex が利用上限を通知し、判定を返さず終了した。
was_necessary: yes
could_avoid_by: unknown
avoidance_idea: 利用可能になってから新しい読み取り専用コンテナでレビューを行う。
user_action: 続行を指示
resumed: yes
status: open

### 2027-01-01-225327867 反証した blocking 指摘が再評価でも維持され、merge せずに停止した
date: 2027-01-01
workflow: task-manager
stopped_at: task-manager Phase 3（2回目のレビュー後）
issue_pr: #802 / PR #805
stop_type: other
stop_reason: install.sh が .toolkit を .gitignore に登録しない条件（手書きの .toolkit 行の後に否定規則がある場合、グローバル除外設定だけで除外されている場合）が blocking と指摘された。親は適格基準を満たさないとして再現結果を添えて反証したが、レビュアーは完了条件の未達として維持した。task-manager Phase 3 は、再評価後も未解消の対立があれば merge せず停止すると定めている。
was_necessary: yes
could_avoid_by: unknown
avoidance_idea: なし
user_action: 記録時点では判断待ち
resumed: no
status: open

### 2027-01-01-144710841 親の導入リンクが worker の状態検査で未追跡として残った
date: 2027-01-01
workflow: task
stopped_at: task Phase 2 ガード
issue_pr: #803 / PR #807
stop_type: environment_error
stop_reason: task.md の clean 条件に対し、worktree-status.sh は開始時から存在する .claude と .codex を未追跡と報告した。指定の stash push では退避対象がなかった。
was_necessary: unclear
could_avoid_by: skill_change
avoidance_idea: 親の manifest にある自己作成リンクを worker からも照合できるようにする。
user_action: none
resumed: no
status: open

### 2027-01-02-125547797 承認範囲にルート AGENTS.md が不足していたため Phase 1 Step 3.0 で再承認待ち停止
date: 2027-01-02
workflow: task
stopped_at: task Phase 1 Step 3.0
issue_pr: #843 / PR #844
stop_type: other
stop_reason: components/AGENTS.md の更新に対してルート AGENTS.md が承認済みプランの変更対象に含まれておらず、tests/commands/test-work-host.sh の管理ブロック一致検査を満たせないため、commands/task.md Phase 1 Step 3.0（承認済みプランの範囲変更時は実装を止めて再承認を得る）に従い停止した。原因のミス記録: 2027-01-02-125534805 components/AGENTS.md の編集に対してルート AGENTS.md が承認範囲から漏れた。
was_necessary: yes
could_avoid_by: skill_change
avoidance_idea: プラン策定時に components/AGENTS.md を編集する場合は、ルート AGENTS.md の管理ブロック同期と tests/commands/test-work-host.sh の一致検査を確認して承認対象に含める。
user_action: 再承認待ち
resumed: no
status: open

### 2027-01-02-213851789 承認後の実装開始直後に Codex 利用枠の上限で停止
date: 2027-01-02
workflow: task-manager
stopped_at: task-manager Phase 1 の実装 worker（resume-approved 後、テスト作成中）
issue_pr: #843 / PR #844
stop_type: environment_error
stop_reason: Codex が利用上限を報告し、worker_status が failed で終了した。task-manager.md の「失敗と中断」に従い、自動の再実行も他の agent への切り替えもせず停止した。
was_necessary: yes
could_avoid_by: unknown
avoidance_idea: 起動前に残りの利用枠を確認できれば、枠の回復後に始めるかを先に選べる。
user_action: 未定（停止を報告した時点）
resumed: no
status: open

### 2027-01-02-220455960 docs-sync.md の指定どおりのコミット件名が deliver-pr.py の検査で拒否され、PR 作成前に停止
date: 2027-01-02
workflow: git-pr
stopped_at: task-manager「container handoff 後」手順2（deliver-pr.py task の commits 検査）
issue_pr: #843 / PR #844
stop_type: spec_ambiguity
stop_reason: docs-sync.md Phase 2 Step 3 は `docs: sync documentation` という件名を指定しているが、deliver-pr.py は全コミットに `<type>(#<issue番号>): ` の形式を要求し、`STOP: commit subject` で終了した。git-pr.md の「その他の異常は停止して報告する」に従い停止した。push と PR 作成は行われていない。
was_necessary: no
could_avoid_by: doc
avoidance_idea: docs-sync.md のコミット件名を、/task から呼ばれた場合は `docs(#<N>): sync documentation` にして、task.md のコミットの規則と deliver-pr.py の検査に合わせる。
user_action: 未定（停止を報告した時点）
resumed: no
status: open
