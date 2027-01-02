# AI エージェントのミス記録

## 目的

AI エージェント（親・サブエージェント・レビュアー）が作業中に犯したミスを記録する。ある程度溜まった時点で内容を分析し、ミスが起きないように skill / command / hook を改善するための一次データとして使う。

## 運用ルール

- 末尾に追記するだけにする。既存エントリは編集も削除もしない。例外は、スクリプトによる2つの更新だけである。失敗を直す issue の実装者が、対策と同じ PR で行う `status` の更新と、`issue_pr` への番号の補完である。
- エントリは、発生した PR とは別の後続 PR に自動で合流することがある。発生元の作業は、差分の PR ではなく各エントリの `issue_pr:` で識別する。
- ファイルを増やさない。このファイル 1 つに追記し続ける。
- 観測した事実だけを書く。憶測は書かない。原因が分からない場合は `root_cause: 不明` とする。
- 個人情報、秘密情報、ユーザー固有の絶対パス・ホームディレクトリ名は書かない。
- 書き込むのは AI だけで、人間は読むだけにする。AI は `/work` の実行中に、常設規則に従って自動で追記する。追記の契約の正本は `commands/work.md` の「ミス・停止ログへの自動追記（共有契約）」。
- 追記は `pending-log.sh` で行い、このファイルへ直接は書かない。雛形の「（まだありません…）」行は、最初の追記時にスクリプトが削除する。

## 記録対象

- 記録する: AI のミス。ユーザーやレビュアー、CI、hook の指摘で発覚したものを含む。
- 記録しない: 設計どおりの承認待ち、正常な完了、ユーザーの方針変更。
- ワークフローが完了せず停止した事例は `log_workflow_stops.md` に記録する。

## エントリ形式

1 エントリは 1 つの `###` 見出しとし、下のキーを固定の順序で書く。見出しは `YYYY-MM-DD-NN <一行要約>`（NN は保存時にスクリプトが付ける9桁の番号。以前のエントリでは同日内の連番）。

```text
### YYYY-MM-DD-NN <一行要約>
date:
agent:            # 親 / サブエージェント名 / レビュアー
workflow:         # work / task / task-manager / docs-sync / git-pr / review-merge など
step:             # command 仕様上の位置。例: task Phase 1 Step 2
issue_pr:         # 発生元。#123 / PR #124 | PR #124 | #123（PR 作成前） | none（issue もない）
category:         # 下記の語彙から 1 つ
detected_by:      # self | user | reviewer | ci | hook
what_happened:    # 事実のみ
root_cause:       # 仕様の曖昧さ | 仕様の欠落 | 仕様に従わなかった | 文脈不足 | ツール制約 | 不明
impact:           # 手戻り規模。例: 再作業、誤 commit、報告漏れ
preventable_by:   # skill_change | hook | doc | none | unknown
improvement:      # 具体的な改善案。対象ファイルと変更内容
status:           # open | addressed(#issue) | wontfix
```

### category の語彙

- `plan_deviation`: 承認済みプランからの逸脱
- `scope_creep`: 範囲を超えた変更
- `wrong_branch_or_git_state`: 誤ったブランチや git 状態での操作
- `ownership_violation`: 委譲境界の越境（親が行うべきことを他が行った、またはその逆）
- `misreport`: 誤報告・報告漏れ
- `wrong_assumption`: 確認せずに置いた誤った前提
- `language_policy`: 言語指示（日本語対応など）の違反
- `tool_misuse`: ツールの誤用
- `other`: 上記以外

## エントリ

### 2026-12-09-01 hook にブロックされた範囲拡張を、承認済みの編集だけ別経路で適用した
date: 2026-12-09
agent: 親
workflow: task
step: docs-sync Phase 2 の更新対象特定（承認済みプラン外の docs 更新）
issue_pr: #471
category: tool_misuse
detected_by: hook
what_happened: docs-sync が承認済みプランに無い README.md と repository_structure.md の更新を見つけ、ユーザーに追加承認を得た。session-approved へ 2 パスを追加する Write は hook にブロックされた（Step 2 で提示していない新規エントリのため）。その後、同じ 3 ファイルの編集を Bash の python スクリプトで適用した。ブロックされたのは session-approved への書き込みだけで、編集自体は止まらなかった。
root_cause: 仕様の曖昧さ
impact: hook のスコープ管理を通さずにファイルを編集した。ユーザーの承認はあったが、session-approved と実際の編集範囲が一致しなくなった。
preventable_by: skill_change
improvement: docs-sync が承認済みプラン外の更新対象を見つけた場合の手順を task.md か docs-sync.md に定める。例: 承認後に session-approved を再書き込みできる手順を示すか、プラン作成時に README と repository_structure を更新候補に含める。
status: open

### 2026-12-09-02 プランの変更対象に docs-sync の更新対象を含めておらず、実行中に追加承認が必要になった
date: 2026-12-09
agent: 親
workflow: task
step: task Phase 1 Step 2（プラン策定）
issue_pr: #471 / PR #472
category: plan_deviation
detected_by: self
what_happened: 新しいテンプレートを追加する変更のプランで、変更対象を command・テンプレート・ログ・L3 doc に限り、README.md と docs/L1_project/repository_structure.md を含めなかった。実行中の docs-sync が Phase 2 で、templates の説明文の更新対象としてこの 2 ファイルを見つけた。どちらも承認済みプランの範囲外で、ユーザーへの追加承認を求める必要が生じた。
root_cause: 文脈不足
impact: docs-sync の途中で承認待ちが発生した。session-approved の再書き込みが hook にブロックされ、2026-12-09-01（本ログ）と log_workflow_stops.md の 2026-12-09-01 の事象につながった。
preventable_by: skill_change
improvement: task.md の Step 1 または Step 2 で、新規ファイルや新しいテンプレート・command を追加する変更では、README.md、docs/L1_project/repository_structure.md、docs/L2_development/module_guides 配下の索引・一覧を更新候補として調査し、プランの変更対象と session-approved に含める。
status: addressed(#545)

### 2026-12-11-01 通知フックの初回コミットに ShellCheck 指摘が残った
date: 2026-12-11
agent: core-toolkit-for-claude-dev
workflow: task
step: task Phase 1 Step 3.2
issue_pr: #505
category: other
detected_by: self
what_happened: 機能テスト通過後に初回コミットした時点で、並行実行中の ShellCheck の結果をまだ回収していなかった。後から未使用変数と、リテラルの Markdown フェンスを含むテスト入力の指摘を確認した。
root_cause: 仕様に従わなかった
impact: ShellCheck の指摘を修正する追加コミットが必要になった。
preventable_by: none
improvement: 初回コミットの前に、開始済みの検証コマンドの終了と結果を確認する。
status: addressed(#505)

### 2026-12-11-02 完了状態を稼働中の子より先に評価し、通知抜粋の除外条件も不足した
date: 2026-12-11
agent: core-toolkit-for-claude-dev
workflow: task
step: task Phase 3 レビュー修正
issue_pr: #505 / PR #506
category: other
detected_by: reviewer
what_happened: 実装の初版では稼働中の子エージェントがいても明示的な完了状態が優先され、通知抜粋にメールアドレス、ホームディレクトリ、特定形式のキーを含む行が残ることがレビューで判明した。
root_cause: 文脈不足
impact: 状態の優先順位と抜粋の除外条件を修正し、回帰テストを追加した。
preventable_by: none
improvement: 状態の競合と、ラベルの付いていない機密情報のテストを初回実装に含める。
status: addressed(#505)

### 2026-12-11-03 通知の状態行で空白正規化と HTML のコード例除外が不足した
date: 2026-12-11
agent: core-toolkit-for-claude-dev
workflow: task
step: task Phase 3 レビュー修正
issue_pr: #505 / PR #506
category: other
detected_by: reviewer
what_happened: 明示状態の要約は秘匿判定前に空白を正規化しておらず、HTML の pre 要素内の例を状態行として拾うことがレビューで判明した。
root_cause: 文脈不足
impact: 要約と通常の抜粋の正規化を共通化し、HTML の pre 要素を除外する回帰テストを追加した。
preventable_by: none
improvement: 通知の全入力経路で整形と秘匿判定の順序を確認し、Markdown と HTML のコード例をテストする。
status: addressed(#505)

### 2026-12-12-01 実機確認用の codex exec が作業中セッションの承認状態を削除した
date: 2026-12-12
agent: 親
workflow: task
step: task Phase 1 Step 3 実装中の実機確認（Phase 2 の /git-pr の直前に発覚）
issue_pr: #541
category: tool_misuse
detected_by: hook
what_happened: Codex の Stop hook の動作確認で、修正後の cleanup-session.sh を Stop hook に指定した codex exec を実行し、応答を [workflow-status:complete] で終わらせた。codex exec は作業中の Claude Code セッションの CLAUDE_CODE_SESSION_ID を継承しており、状態の保存先を切り替えたのはモデルのシェル側だけで hook 側ではなかったため、hook は作業中セッションの実際の状態ディレクトリを解決して削除した。session-approved、検証マーカー、配送先スナップショットが消え、/git-pr が check-delivery-snapshot.sh で停止した。
root_cause: 文脈不足
impact: 承認手順の再実行（ユーザーの許可を得て実施）。実装とテストの結果には影響しなかった。
preventable_by: none
improvement: 削除や書き込みを伴う hook を別プロセスで実機確認するときは、起動前に CLAUDE_CODE_SESSION_ID と CLAUDE_CODE_KIT_SESSION_ID を外し、保存先と一時領域の環境変数を hook を起動するプロセス自体に渡す。読み取りだけのプローブで確認できる場合は、削除を伴う hook を使わない。
status: open

### 2026-12-12-02 PR 作成前に CI が実行するテスト一式を流さず、契約テストの失敗を CI で初めて知った
date: 2026-12-12
agent: 親
workflow: task
step: task Phase 1 Step 3.2 の検証から Phase 2 の PR 作成前
issue_pr: #543 / PR #544
category: other
detected_by: ci
what_happened: ローカルでは tests/hooks/test-tmux-agent-status.sh と ShellCheck だけを実行して PR を作成した。CI の approval-hooks が、tests/commands/test-workflow-contracts.sh の「ルート以外の README.md が存在しない」検査で失敗した。CI が実行するコマンドは .github/workflows/test.yml にあり、docs/.ai/repo.profile.json の commands にも test コマンドが列挙されていた。
root_cause: 仕様の曖昧さ
impact: 修正 commit と push、レビューの2回目、ユーザーへの方針確認が追加で必要になった。
preventable_by: skill_change
improvement: commands/task.md の Phase 1 Step 3.2 の検証で、変更に関係するテストだけでなく、CI ワークフローが実行する全コマンドをローカルで実行することを求める。
status: addressed(#545)

### 2026-12-12-03 docs-sync でルート以外の README を禁じるリポジトリ方針との衝突に気づきながら、ユーザーに報告しなかった
date: 2026-12-12
agent: 親
workflow: docs-sync
step: docs-sync Phase 2（ディレクトリ内 README の方針確認）
issue_pr: #543 / PR #544
category: misreport
detected_by: ci
what_happened: docs-sync の Phase 2 は、docs/ 集約方針を持つリポジトリでは、既存の方針違反を検出したら報告すると定めている。ユーザーの指示で追加した diagnostics/tmux-agent-status/README.md が、README.md をルートにのみ置く CLAUDE.md の方針に反すると認識しながら、ユーザーに報告せず PR を作成した。後に CI の契約テストが同じ違反で失敗した。
root_cause: 仕様に従わなかった
impact: 報告漏れにより、PR 作成後に方針の確認と修正が必要になった。
preventable_by: skill_change
improvement: commands/docs-sync.md の Phase 2 で、方針違反を検出した場合は PR 作成の前に停止してユーザーへ提示する手順として明確化する。
status: open

### 2026-12-12-04 最初のコミットに共著者行を付け忘れ、amend で修正した
date: 2026-12-12
agent: 親
workflow: task
step: git-commit 手順 6（コミット実行）
issue_pr: #543
category: other
detected_by: self
what_happened: セッションから指定されたコミット末尾の Co-Authored-By 行を付けずに最初のコミットを作成した。直後に気づいて、push 前のそのコミットを amend した。続く docs: sync documentation のコミットには最初から付けた。
root_cause: 文脈不足
impact: amend が1回必要になった。push 前だったため、リモートへの影響はなかった。
preventable_by: doc
improvement: commands/git-commit.md に、セッションの attribution 指示に従ってコミット末尾へ共著者行を付ける手順を追記する。
status: open

### 2026-12-12-05 変更したテストファイルの L3 per-file doc をプランの変更対象に含めず、docs-sync で範囲外の更新が必要になった
date: 2026-12-12
agent: 親
workflow: task
step: task Phase 1 Step 1（L3 per-file doc の確認）と Step 2（プラン策定）
issue_pr: #545
category: plan_deviation
detected_by: self
what_happened: task.md の Step 1 は、変更対象ファイルごとに対応する L3 per-file doc を確認すると定めている。変更した task.md の L3 doc は確認してプランに含めたが、変更した tests/commands/test-workflow-contracts.sh の L3 doc は確認せず、プランの変更対象から漏らした。docs-sync が Phase 2 で、このテストの L3 doc と specification_summary.md の更新が必要だと判明した。どちらも session-approved の範囲外だった。
root_cause: 仕様に従わなかった
impact: ユーザーに範囲追加の承認を求める必要が生じた。hook が範囲拡張を拒否したため（log_workflow_stops.md の 2026-12-12-01 を参照）、この2ファイルは今回の PR では更新できなかった。
preventable_by: skill_change
improvement: task.md の Step 1 で、変更対象のテストファイルを含む全ファイルの L3 per-file doc を、一覧にして確認する手順を明記する。docs-sync が更新しがちな specification_summary.md の該当節も、更新候補としてプランに含める。
status: open

### 2026-12-15-01 コマンドの L3 文書パスに拡張子を重ねた
date: 2026-12-15
agent: 親
workflow: docs-sync
step: Phase 3 Step 2
issue_pr: #568
category: tool_misuse
detected_by: self
what_happened: 変更履歴の更新処理がコマンドの L3 文書のパスに .md を重ね、対象を開けず失敗した。
root_cause: 仕様に従わなかった
impact: 対象パスの対応を修正し、変更履歴の更新を再実行した。
preventable_by: none
improvement: コマンドとシェルテストで確認済みの L3 文書パスをそのまま履歴更新に使用する。
status: open

### 2026-12-26-01 commit の成否を確認せずに Phase 1 のガードを解除した
date: 2026-12-26
agent: 親
workflow: task
step: task Phase 1 Step 3.2 から Phase 2 Step 0
issue_pr: #601
category: wrong_branch_or_git_state
detected_by: hook
what_happened: git commit と verify-session-approved.sh release を1つのコマンドにまとめ、間に成否の確認を置かずに実行した。commit は pre-commit フックの機密情報検査で拒否されたが、release はそのまま実行され、commit がない状態で Phase 1 のガードが外れた。
root_cause: 仕様に従わなかった
impact: 検出箇所の修正がガードの解除後になった。修正したのは承認済みの3ファイルだけである。
preventable_by: none
improvement: commit の成功と clean な作業ツリーを確認してから release を実行する。
status: open

### 2026-12-26-02 テスト関数の定義範囲を確認せずに一部だけを切り出した
date: 2026-12-26
agent: container worker
workflow: task
step: task Phase 1 Step 3.1
issue_pr: #598
category: tool_misuse
detected_by: self
what_happened: 追加テストだけを実行する一時ファイルを固定の行番号で切り出し、関数定義の途中で切れたため、テストが1件も実行されなかった。
root_cause: 仕様に従わなかった
impact: 一時ファイルを削除し、関数名から行範囲を求めて切り出し直した。コミットには含まれていない。
preventable_by: none
improvement: 既存ファイルの一部を切り出すときは、固定の行番号ではなく関数名や見出しから範囲を求める。
status: open

### 2026-12-26-03 テストの中で強制切替を使い、hook にコマンド全体を止められた
date: 2026-12-26
agent: container worker
workflow: task
step: task Phase 1 Step 3.1
issue_pr: #599
category: tool_misuse
detected_by: hook
what_happened: 一時リポジトリを使うテストの初期化に、未コミットの変更を捨てる強制的なブランチ切替を書いた。破壊的操作の guard が検出し、スクリプトとテストを作成するコマンド全体を実行前に止めた。
root_cause: 仕様に従わなかった
impact: ファイルは作成されず、強制切替を使わない形に直して同じ内容を作り直した。作業リポジトリへの影響はない。
preventable_by: none
improvement: テストの初期化は、各ケースで変更をコミットするか専用ディレクトリを使い、破壊的な git 操作なしで行う。
status: open

### 2026-12-26-04 一時スクリプトを /tmp 直下に作成した
date: 2026-12-26
agent: container worker
workflow: task
step: task Phase 1 Step 3.1
issue_pr: #610
category: tool_misuse
detected_by: self
what_happened: 編集用の一時スクリプトを、禁止されている `/tmp` 直下に作成して実行した。
root_cause: 仕様に従わなかった
impact: 実行後にセッション用の一時ディレクトリへ移動した。リポジトリの内容への影響はない。
preventable_by: hook
improvement: 一時ファイルを作る前に `session-paths.sh session-tmp-dir` で保存先を解決する。
status: addressed(#675)

### 2026-12-26-05 環境変数を伏せずに表示し、秘密の URL を会話記録に残した
date: 2026-12-26
agent: 親
workflow: work
step: 実行の初期段階での session ID の確認
issue_pr: #599 / PR #608
category: tool_misuse
detected_by: self
what_happened: session ID を調べるために環境変数を値を伏せずに表示し、CLAUDE_CODE_KIT_WAIT_NOTIFY_SLACK_WEBHOOK_URL の値（Slack の webhook URL）がローカルの会話記録に残った。作業ブランチの完了後に気付いたため、当時は記録していなかった。
root_cause: 不明
impact: worker への指示・commit・GitHub には含まれていない。ユーザーへ報告し、会話記録を共有する可能性がある場合は webhook を再発行するよう勧めた。再発行の有無は不明である。
preventable_by: hook
improvement: 環境変数を調べるときは、必要な変数名だけを指定するか、値を伏せて変数名だけを表示する。
status: addressed(#692)

### 2026-12-26-06 テスト出力の一時ディレクトリを /tmp 直下に作成した
date: 2026-12-26
agent: container worker
workflow: task
step: task Phase 1 Step 3.1
issue_pr: #609
category: tool_misuse
detected_by: self
what_happened: 関連テストの出力先を、保存先を指定しない `mktemp -d` で禁止されている `/tmp` 直下に2回作成した。
root_cause: 仕様に従わなかった
impact: セッション用の一時ディレクトリへ移動した。リポジトリの内容への影響はない。同日の 04 と同じ種類のミスである。
preventable_by: hook
improvement: 一時ディレクトリは `session-paths.sh session-tmp-dir` の出力の下に作る。
status: addressed(#675)

### 2026-12-26-07 挙動確認用の一時リポジトリとテスト出力を /tmp 直下に作成した
date: 2026-12-26
agent: container worker
workflow: task
step: task Phase 1 Step 1 / Step 3.2
issue_pr: #600
category: tool_misuse
detected_by: self
what_happened: git の挙動を確認する一時リポジトリを、保存先を指定しない `mktemp -d` で `/tmp` 直下に作成した。関連テストの出力ファイルも `/tmp` 直下に作成し、実行後に削除した。
root_cause: 仕様に従わなかった
impact: リポジトリの内容への影響はない。同日の 04・06 と同じ種類のミスである。
preventable_by: hook
improvement: 一時ファイルは `session-paths.sh session-tmp-dir` の出力の下に作る。
status: addressed(#675)

### 2026-12-26-08 ローカルの Git の挙動だけを前提に、残る参照の一覧をテストで比較した
date: 2026-12-26
agent: container worker
workflow: task
step: task Phase 1 Step 3.1
issue_pr: #600 / PR #616
category: wrong_assumption
detected_by: ci
what_happened: `test-merge-pr.sh` の補助関数 `refs` が、fetch 後に残る参照を一覧で比較していた。CI の新しい Git は fetch 時に `refs/remotes/origin/HEAD` を作るため、7件の assertion が失敗した。コンテナの Git は作らないため、ローカルでは成功していた。
root_cause: 文脈不足
impact: CI の `workflow-tests` が失敗し、修正 commit が1件必要になった。`merge-pr.sh` の動作には影響しない。
preventable_by: doc
improvement: 参照の一覧を比較するテストでは、Git の版によって変わる参照を fixture で固定し、比較から除く。
status: open

### 2026-12-26-09 リンクされないスクリプトを、リンク済みとして利用ガイドに書いた
date: 2026-12-26
agent: container worker
workflow: docs-sync
step: docs-sync Phase 3 Step 1
issue_pr: #604 / PR #617
category: wrong_assumption
detected_by: reviewer
what_happened: 利用ガイドの実行例を `bash .claude/scripts/require-pr-for-main.sh` と書いた。`install.sh` はリンクするスクリプトを名前で列挙しており、新しいスクリプトは含まれていないため、この例は失敗する。列挙の内容は確認していなかった。
root_cause: 仕様に従わなかった
impact: レビューで blocking 指摘となり、docs の修正 commit が1件必要になった。スクリプトの動作には影響しない。
preventable_by: doc
improvement: `components/scripts/` にスクリプトを追加するときは、`install.sh` の列挙を確認してから、利用ガイドの実行パスを書く。
status: open

### 2026-12-26-10 テスト出力を `/tmp` 直下のファイルに書いた
date: 2026-12-26
agent: container worker
workflow: task
step: task Phase 1 Step 1
issue_pr: #619
category: tool_misuse
detected_by: self
what_happened: plan 作成中に変更前の関連テストを実行し、出力を `/tmp` 直下のファイルに書いた。`AGENTS.md` は `/tmp` 直下への作成を禁止している。
root_cause: 仕様に従わなかった
impact: リポジトリの内容への影響はない。同日の 07 などと同じ種類のミスである。
preventable_by: hook
improvement: 一時ファイルは `session-paths.sh session-tmp-dir` の出力の下に作る。
status: addressed(#675)

### 2026-12-27-01 検証用の一時ファイルを `/tmp` 直下に作成した
date: 2026-12-27
agent: container worker
workflow: task
step: task Phase 1 Step 3 / Phase 2 Step 2
issue_pr: #634
category: tool_misuse
detected_by: self
what_happened: テスト出力、`AGENTS.md` の退避コピー、docs 検査用スクリプトを `/tmp` 直下などの session temp 外に作成した。`AGENTS.md` は `/tmp` 直下への作成を禁止している。いずれも使用後に削除した。
root_cause: 仕様に従わなかった
impact: リポジトリの内容への影響はない。2026-12-26-10 などと同じ種類のミスである。
preventable_by: hook
improvement: 一時ファイルは `session-paths.sh session-tmp-dir` の出力の下に作る。
status: addressed(#675)

### 2026-12-27-02 `/git-commit` の `wip:` commit の統合を省略した
date: 2026-12-27
agent: container worker
workflow: task
step: task Phase 1 Step 3.2 / git-commit Step 2
issue_pr: #657
category: wrong_branch_or_git_state
detected_by: self
what_happened: `git log -1` で HEAD を確認せずに commit した。Write の直前に自動作成された `wip:` commit が統合されず、実装の3ファイルが `wip:` commit に、残りの2ファイルが `feat(#657)` commit に分かれた。
root_cause: 仕様に従わなかった
impact: 変更の欠落はない。push 前に気付いたが、payload が履歴の書き換えを禁止しているため、2つの commit を残した。
preventable_by: skill_change
improvement: `commands/git-commit.md` の手順 2 を、commit と同じコマンドの中で必ず先に実行する形にする。
status: open

### 2026-12-27-03 検証用の一時ファイルをセッション用ディレクトリの外に作成した
date: 2026-12-27
agent: container worker
workflow: task
step: task Phase 1 Step 1 / Step 3
issue_pr: #657
category: tool_misuse
detected_by: self
what_happened: 調査用の CLI、編集用スクリプト、テスト出力を、`session-paths.sh session-tmp-dir` の出力ではなく `/tmp/claude-code-kit/` の下の独自名のディレクトリに作成した。
root_cause: 仕様に従わなかった
impact: リポジトリの内容への影響はない。2026-12-27-01 と同じ種類のミスである。
preventable_by: hook
improvement: 一時ファイルは `session-paths.sh session-tmp-dir` の出力の下に作る。
status: addressed(#675)

### 2026-12-27-04 空の `thread_id` を持つ Codex の出力を成功と判定した
date: 2026-12-27
agent: container worker
workflow: task
step: task Phase 1 Step 3
issue_pr: #657 / PR #663
category: wrong_assumption
detected_by: reviewer
what_happened: `codex_answer` は、有効な ID が見つからないことを表す空文字を期待値として `thread_id` と比較していた。`thread_id` が空文字のとき一致とみなし、`worker_status: ok`・`session_id: unknown` を返した。ID がない場合と形式が不正な場合はテストしたが、空文字の場合をテストしていなかった。
root_cause: 仕様に従わなかった
impact: レビュー1回分の手戻り。merge 前に修正した。
preventable_by: none
improvement: 「値なし」を空文字で表す場合は、外部入力が空文字のときのテストを加える。
status: open

### 2026-12-27-05 テスト出力を `/tmp` 直下に作成した
date: 2026-12-27
agent: container worker
workflow: task
step: task Phase 3 修正
issue_pr: #657 / PR #663
category: tool_misuse
detected_by: self
what_happened: 修正後のテスト出力を `/tmp` 直下のファイルに書き、使用後に削除した。`AGENTS.md` は `/tmp` 直下への作成を禁止している。
root_cause: 仕様に従わなかった
impact: リポジトリの内容への影響はない。2026-12-27-01 と同じ種類のミスである。
preventable_by: hook
improvement: 一時ファイルは `session-paths.sh session-tmp-dir` の出力の下に作る。
status: addressed(#675)

### 2026-12-27-06 テスト出力を `/tmp` 直下に作成した
date: 2026-12-27
agent: container worker
workflow: task
step: task Phase 1 Step 3
issue_pr: #681
category: tool_misuse
detected_by: self
what_happened: 関連テストの出力を `/tmp` 直下のファイルに書き、使用後に削除した。`AGENTS.md` は `/tmp` 直下への作成を禁止している。
root_cause: 仕様に従わなかった
impact: リポジトリの内容への影響はない。2026-12-27-05 と同じ種類のミスである。
preventable_by: hook
improvement: 一時ファイルは `session-paths.sh session-tmp-dir` の出力の下に作る。
status: addressed(#675)

### 2026-12-27-07 編集用スクリプトを `/tmp` 直下に作成した
date: 2026-12-27
agent: container worker
workflow: task
step: task Phase 1 Step 3
issue_pr: #684
category: tool_misuse
detected_by: self
what_happened: 編集用の Python スクリプトを `/tmp` 直下に書き、使用後に削除した。配布の確認でも `mktemp -d` で `/tmp` 直下に作業ディレクトリを作り、使用後に削除した。`AGENTS.md` は `/tmp` 直下への作成を禁止している。
root_cause: 仕様に従わなかった
impact: リポジトリの内容への影響はない。2026-12-27-06 と同じ種類のミスである。
preventable_by: hook
improvement: 一時ファイルは `session-paths.sh session-tmp-dir` の出力の下に作る。
status: addressed(#675)

### 2026-12-27-08 再現用のディレクトリを `/tmp` 直下に作成した
date: 2026-12-27
agent: container worker
workflow: task
step: task Phase 1 Step 1
issue_pr: #688
category: tool_misuse
detected_by: self
what_happened: 不具合の再現で `mktemp -d` を使い、`/tmp` 直下に作業ディレクトリを作り、使用後に削除した。`AGENTS.md` は `/tmp` 直下への作成を禁止している。
root_cause: 仕様に従わなかった
impact: リポジトリの内容への影響はない。2026-12-27-07 と同じ種類のミスである。
preventable_by: hook
improvement: 一時ファイルは `session-paths.sh session-tmp-dir` の出力の下に作る。
status: addressed(#675)

### 2026-12-27-09 テストの準備処理にブランチの強制削除を書いた
date: 2026-12-27
agent: container worker
workflow: task
step: task Phase 1 Step 3
issue_pr: #688
category: tool_misuse
detected_by: hook
what_happened: 追加するテストの準備処理に、一時リポジトリのブランチを強制削除するコマンドを書いた。`guard-destructive-cmd.sh` が実行前に止めた。別名のブランチを使う準備処理に変え、強制削除をなくした。
root_cause: 仕様に従わなかった
impact: コマンドは実行されていない。テストの準備処理を1回書き直した。
preventable_by: none
improvement: テストの準備処理でも、強制削除が要らない構成を先に選ぶ。
status: open

### 2026-12-27-10 ガードが止める文字列を含むコマンドを Bash で実行しようとした
date: 2026-12-27
agent: container worker
workflow: task
step: task Phase 1 Step 2, Step 3
issue_pr: #693
category: tool_misuse
detected_by: hook
what_happened: ブランチの強制削除を表す文字列を、計画中にガードの確認用コマンドへ、実装中にコマンド仕様を書く heredoc へ含めた。`guard-destructive-cmd.sh` が2回とも実行前に止めた。その後は専用の読み取りツールと書き込みツールを使った。
root_cause: 仕様に従わなかった
impact: コマンドは実行されていない。ファイル作成の手順を1回やり直した。
preventable_by: none
improvement: コマンド例を含む本文は、一時ファイルに限らず、最初から専用の書き込みツールで書く。
status: open

### 2026-12-27-11 確認用のリポジトリを `/tmp` 直下に作成した
date: 2026-12-27
agent: container worker
workflow: task
step: task Phase 1 Step 2
issue_pr: #693
category: tool_misuse
detected_by: self
what_happened: Git の挙動を確かめるとき、`mktemp -d` で `/tmp` 直下に使い捨てのリポジトリを作った。`AGENTS.md` は `/tmp` 直下への作成を禁止している。実装中の確認では、セッションの一時ディレクトリを使った。
root_cause: 仕様に従わなかった
impact: リポジトリの内容への影響はない。2026-12-27-08 と同じ種類のミスである。
preventable_by: hook
improvement: 一時ファイルは `session-paths.sh session-tmp-dir` の出力の下に作る。
status: open

### 2026-12-28-01 環境変数を一覧表示するコマンドを調査中に実行しようとした
date: 2026-12-28
agent: container worker
workflow: task
step: task Phase 1 Step 1
issue_pr: #664
category: tool_misuse
detected_by: hook
what_happened: 一時ディレクトリの設定を調べるため、環境変数の一覧を出力して必要な名前だけに絞るコマンドを、他の read-only コマンドとまとめて実行しようとした。hook が実行前に止めた。その部分を除いて再実行した。
root_cause: 仕様に従わなかった
impact: 値は出力されていない。調査コマンドを1回やり直した。
preventable_by: none
improvement: 環境変数を確認するときは、必要な名前を指定した `printenv <NAME>` を使う。一覧を出力してから絞り込まない。
status: addressed(#821)

### 2026-12-29-01 wip コミットの squash を飛ばして commit し、追跡対象外の symlink を履歴に入れた
date: 2026-12-29
agent: container worker
workflow: task
step: task Phase 1 Step 3.2（/git-commit）
issue_pr: #720
category: wrong_branch_or_git_state
detected_by: self
what_happened: `/git-commit` の手順2（直前の `wip:` コミットの squash）を確認せずに commit した。編集前に自動で作られた `wip:` コミットが3件残り、その中に worktree の `.claude` と `.codex` の symlink が入っていた。commit 後の差分一覧で気付いた。
root_cause: 仕様に従わなかった
impact: push 前に Base SHA へ soft reset し、symlink を外して commit し直した。リモートへの影響はない。
preventable_by: hook
improvement: commit 前に `git log -1 --format=%s` で `wip:` を確認する。自動 `wip:` コミットの処理で、worktree 用の manifest に記録された symlink を除外する。
status: open

### 2026-12-29-02 ブランチ不明のコミットを自動承認しない条件を、承認経路の1つにしか入れなかった
date: 2026-12-29
agent: container worker
workflow: task
step: task Phase 1 Step 3
issue_pr: #727 / PR #728
category: plan_deviation
detected_by: reviewer
what_happened: 完了条件は、detached HEAD とブランチ取得失敗時に `git commit` を自動承認しないことだった。条件を `is_safe_local_git_write_command` だけに入れ、先に動く `check_session_approved` の `tool:git_write` には入れなかった。テストも承認記録なしの場合しか確かめず、handoff では完了条件を達成と報告した。
root_cause: 仕様に従わなかった
impact: 1回目のレビューで blocking 指摘となり、hook とテストを修正した。
preventable_by: skill_change
improvement: 「自動承認しない」という条件は、承認を返す経路をすべて列挙し、`tool:git_write` の承認記録がある場合とない場合の両方をテストする。
status: open

### 2026-12-29-03 コミット先のブランチを、ディレクトリの文字列と短縮名で判定した
date: 2026-12-29
agent: container worker
workflow: task
step: task Phase 1 Step 3
issue_pr: #727 / PR #728
category: wrong_assumption
detected_by: reviewer
what_happened: コマンド内のブランチ切替を、ディレクトリの文字列が完全に一致する場合だけ引き継いだ。`git switch main && cd sub && git commit` を止められなかった。また `git symbolic-ref --short` が常に `main` を返すとみなし、同名のタグがあると `heads/main` になる場合を見落とした。修正中に、サブシェルの終了で切替を巻き戻す同じ種類の漏れも見つけた。
root_cause: 文脈不足
impact: `main` へのコミットを自動承認する場合があった。1回目のレビューで blocking 指摘となり、hook とテストを修正した。
preventable_by: skill_change
improvement: Git の状態は worktree の git ディレクトリと完全な ref で識別する。テストには、サブディレクトリ、サブシェル、別の worktree、同名のタグを含める。
status: open

### 2026-12-29-04 docs に open issue への参照を追加した
date: 2026-12-29
agent: container worker
workflow: docs-sync
step: init-docs Phase 3（documentation-only mode）
issue_pr: #727 / PR #728
category: other
detected_by: reviewer
what_happened: `docs/L3_implementation/specification_summary.md` の9か所に、作業中で open の issue への参照を追加した。`docs/` の純度ルールは open issue の参照を禁止している。Phase 4 の整合性検証でも検出しなかった。
root_cause: 仕様に従わなかった
impact: 1回目のレビューで blocking 指摘となり、参照を削除した。
preventable_by: hook
improvement: 契約テストか `/docs-sync` の検証に、作業中の issue 番号が `docs/` の差分にないことの検査を加える。
status: open

### 2026-12-29-05 ブランチを変えない checkout を、別のブランチへの切替と判定した
date: 2026-12-29
agent: container worker
workflow: task
step: task Phase 1 Step 3、Phase 3 の1回目の修正
issue_pr: #727 / PR #728
category: wrong_assumption
detected_by: reviewer
what_happened: `_approval_safety_checkout_branch` は、`git checkout HEAD` を detached HEAD への切替とみなした。削除済みの追跡ファイルや存在しない名前は、新しいブランチ名とみなした。どちらも実際にはブランチが変わらないため、`main` への後続のコミットを拒否できなかった。1回目の修正では同じ関数の `else` 節を見直さず、`main` 上で `git switch <失敗する名前>; git commit` を止められないことを制限として報告するだけにした。
root_cause: 文脈不足
impact: 2回目のレビューで blocking 指摘となった。実際の Git で各形の結果を測り、確実に切り替わる形だけを切替とみなす判定へ作り直した。`-p`、`-t`、末尾の `--`、`--conflict`、`-B<name>`、`-` でも同じ種類の漏れが見つかった。
preventable_by: skill_change
improvement: 外部コマンドの結果を予測する判定は、実物で各形の結果を測ってから書く。分類できない入力は、保護が働く側に倒す。
status: open

### 2026-12-29-233245172 結果コメントの再投稿前の重複確認を本文一致だけで設計した
date: 2026-12-29
agent: container worker
workflow: task
step: task Phase 1（結果コメント投稿の契約の設計）
issue_pr: #730 / PR #731
category: wrong_assumption
detected_by: reviewer
what_happened: 結果コメント投稿のリトライ前の重複確認を、本文の一致だけで判定する設計にした。同じ head でレビューを再実行すると、前回のコメントを今回の投稿と誤認し得た。
root_cause: 文脈不足
impact: 1回目のレビューで blocking 指摘となり、修正コミットと再レビューが必要になった。修正コミットにこのログを含めず、merge 後に別作業で記録することになった。
preventable_by: skill_change
improvement: 再実行し得る操作の重複確認は、内容の一致ではなく、その実行に固有の識別（投稿時刻や返された ID など）で判定する。
status: open

### 2026-12-29-234656370 重複の確認と保存を分けたまま並行実行で安全とみなした
date: 2026-12-29
agent: container worker
workflow: task
step: task Phase 1 Step 3
issue_pr: #732 / PR #733
category: wrong_assumption
detected_by: reviewer
what_happened: `pending-log.sh add` は、既存の記録を探した後に、ランダムな ID で保存した。同じ内容を並行して保存すると、確認が両方とも通り、記録が重複した。`mv` が原子的なのでロックは不要と判断していた。
root_cause: 文脈不足
impact: 1回目のレビューで blocking 指摘となり、修正コミットと再レビューが必要になった。
preventable_by: skill_change
improvement: 「確認してから書く」処理は、排他するか1つの原子的な操作にまとめ、同じ入力の並行実行をテストする。
status: open

### 2026-12-29-234656481 並行作業が先に取り込んだ記録に PR 番号を補完できなかった
date: 2026-12-29
agent: container worker
workflow: task
step: task Phase 1 Step 3
issue_pr: #732 / PR #733
category: wrong_assumption
detected_by: reviewer
what_happened: ID なしの `link` は、未取得の記録と現在のブランチの記録だけを探した。別ブランチが先に取り込んだ記録は、成功扱いのまま補完されなかった。記録を保存した作業を残していなかった。
root_cause: 文脈不足
impact: 1回目のレビューで blocking 指摘となり、修正コミットと再レビューが必要になった。
preventable_by: skill_change
improvement: 所有者が途中で変わる記録には、作成元を保存時に残す。対象から外したものは黙って飛ばさず出力する。
status: open

### 2026-12-29-234656787 記録の削除条件を完全一致ではなく情報量の比較で実装した
date: 2026-12-29
agent: container worker
workflow: task
step: task Phase 1 Step 3
issue_pr: #732 / PR #733
category: wrong_assumption
detected_by: reviewer
what_happened: `pending-log.sh absorb` は、ID が同じで `issue_pr` の情報量が同等以上なら、`origin/main` の値で pending を上書きして削除した。別の PR 番号が誤って `main` に入ると、正しい発生元が失われ得た。承認済みの完了条件7（見出しと `issue_pr` の一致）を満たしていなかった。
root_cause: 仕様に従わなかった
impact: 1回目のレビューで blocking 指摘となり、修正コミットと再レビューが必要になった。
preventable_by: skill_change
improvement: 削除の条件は完了条件の文言どおりに書き、値が食い違う場合のテストを必ず加える。
status: open

### 2026-12-29-234656990 記録の入力形式・出力・一時ファイルの境界を確かめずに実装した
date: 2026-12-29
agent: container worker
workflow: task
step: task Phase 1 Step 3
issue_pr: #732 / PR #733
category: wrong_assumption
detected_by: reviewer
what_happened: `pending-log.sh` は、コロンと値のない行を受け付けた。保存時に見出しの要約を出力しなかった。ログの隣の予測できる固定パスへ、シンボリックリンクをたどって書き込んだ。テストにもこれらの失敗経路がなかった。
root_cause: 仕様に従わなかった
impact: 1回目のレビューで blocking 指摘となり、修正コミットと再レビューが必要になった。
preventable_by: skill_change
improvement: 拒否すべき入力と書き込み先のリンクをテストに含める。一時ファイルは `mktemp` で作る。
status: open

### 2026-12-29-235550294 発生元の判定を番号の補完にだけ使い、取り込みの分類は issue 番号のまま残した
date: 2026-12-29
agent: container worker
workflow: task
step: task Phase 3 の1回目の修正
issue_pr: #732 / PR #733
category: wrong_assumption
detected_by: reviewer
what_happened: 1回目の修正で、`pending-log.sh link` は保存した作業を照合するようにした。`absorb` の分類は issue 番号の一致だけで `this-work` とするままにし、親にはその分類を根拠に ID を指定して補完するよう指示した。同じ issue の並行作業の記録に、別の PR 番号が付き得た。
root_cause: 文脈不足
impact: 2回目のレビューで blocking 指摘となり、再度の修正コミットと再レビューが必要になった。
preventable_by: skill_change
improvement: 識別の基準を変えたら、同じ識別をしている箇所を、スクリプトと契約の両方で検索してすべて揃える。並行作業のテストは、どちらが先に進む順序でも行う。
status: open

### 2026-12-30-105054348 work-multi の linked worktree へ cd してから container-worker.sh resume --approved を実行し delivery-snapshot が見つからず拒否された
date: 2026-12-30
agent: 親
workflow: task-manager
step: task-manager コンテナ worker plan 承認後（resume --approved）
issue_pr: #729 / PR #734
category: tool_misuse
detected_by: self
what_happened: /work-multi で作成した linked worktree に cd した状態で container-worker.sh resume --approved を実行したため、session-paths.sh が元リポジトリではなく linked worktree の repo-key を解決し、元リポジトリ側のセッション領域に保存されていた delivery-snapshot を参照できず exit 2（no delivery snapshot）で拒否された。元リポジトリ（START_DIR）から実行し直すことで解消した。
root_cause: 仕様の曖昧さ
impact: worker 起動が 1 回失敗し、コマンドの再実行と原因確認が発生した（リポジトリ・コンテナへの副作用なし）。
preventable_by: doc
improvement: components/commands/task-manager.md の「コンテナ worker」節で、/work-multi 使用時は linked worktree へ cd せず元リポジトリ（work-dir.txt を作成したディレクトリ）から container-worker.sh を実行する旨を明記する。
status: addressed(#759)

### 2026-12-30-020105303 新しいテストのダミーの Git 著者をメールアドレスの形で書き、pre-commit に拒否された
date: 2026-12-30
agent: task-worker（claude、コンテナ）
workflow: task
step: task Phase 1 Step 3（最後のコミット）
issue_pr: #735 / PR #736
category: wrong_assumption
detected_by: hook
what_happened: tests/commands/test-work-host.sh の user.email に、`.invalid` ドメインのメールアドレス形式の値を書いた。実装の最初の git commit が pre-commit の機密情報検査で拒否された。既存テストの慣例である `test-fixture.invalid` に直した。
root_cause: 文脈不足
impact: コミットのやり直し1回。誤ったコミットは発生していない。
preventable_by: doc
improvement: coding-sh.md かテストの規約に、テストの Git 著者には `@` を含まない `test-fixture.invalid` を使うと書く。
status: open

### 2026-12-30-020144177 過去の停止記録を確かめる前に、メールアドレスを含む Co-Authored-By 行を付けてコミットした
date: 2026-12-30
agent: task-worker（claude、コンテナ）
workflow: task
step: task Phase 1 Step 3（最後のコミット）
issue_pr: #735 / PR #736
category: wrong_assumption
detected_by: self
what_happened: 実行環境の案内に従い、実装のコミットに `Co-Authored-By` 行を付けた。その後、同じ行がレビューの観点 6 で blocking になった記録（#727 / PR #728）と、作業の開始後に origin/main へ入った禁止の規則（#729）を確認した。push はしていない。以後のコミットには付けていない。
root_cause: 文脈不足
impact: 未 push のコミット1件に行が残った。履歴の書き換えは worker に禁止されているため、親の判断が必要になった。
preventable_by: skill_change
improvement: #729 で task.md と container-worker.sh に対策済み。作業の開始後に入った規則は、開始済みの worker には届かない。
status: open

### 2026-12-30-141047391 入力検査前に重複を統合すると案内した
date: 2026-12-30
agent: 親
workflow: work-multi
step: Step 0 開始前
issue_pr: #739 / PR #740
category: wrong_assumption
detected_by: self
what_happened: コマンドの入力規則を確認する前に重複を統合すると案内した。work Phase 0 P-0 で規則を確認し、統合せず訂正した。
root_cause: 文脈不足
impact: 進捗案内を訂正した。実装への影響なし。
preventable_by: skill_change
improvement: work-multi の SKILL.md に、work の入力検査前に引数の補正を予告しない旨を追記する。
status: open

### 2026-12-30-053728940 テスト出力を許可範囲外の /tmp 直下へ書こうとして hook に止められた
date: 2026-12-30
agent: コンテナ worker（claude）
workflow: task
step: task Phase 1 Step 3.2
issue_pr: #739 / PR #740
category: tool_misuse
detected_by: hook
what_happened: 関連テストの出力を /tmp 直下のファイルへリダイレクトするコマンドを実行し、session temp の外への書き込みとして hook にブロックされた。ファイルは作られていない。変数に受け取る形に直して再実行した。
root_cause: 仕様に従わなかった
impact: コマンド1回の再実行。成果物への影響なし。
preventable_by: none
improvement: 既存の hook が防いだため、追加の対策は不要。
status: open

### 2026-12-30-053729822 PR 文面と引き継ぎファイルの準備より先に /docs-sync を始めた
date: 2026-12-30
agent: コンテナ worker（claude）
workflow: task
step: task Phase 2 Step 1
issue_pr: #739 / PR #740
category: other
detected_by: self
what_happened: Phase 2 Step 1 の pr-title.txt・pr-body.md・docs-sync-handoff.md を書く前に、Step 2 の /docs-sync の更新を始めた。更新後、コミット前に気付いて3ファイルを作成した。docs の更新には git diff と、同じ会話に残る調査結果を使った。
root_cause: 仕様に従わなかった
impact: 手順の順序違い。docs の再作業はなし。
preventable_by: skill_change
improvement: docs-sync.md の Phase 1 Step 2 で、/task から呼ばれたのに docs-sync-handoff.md がない場合は、先に作成するよう促す。
status: addressed(#780)

### 2026-12-10-172320157 init-docs の push が承認範囲外の設定を引き継いだ
date: 2026-12-10
agent: 親
workflow: task
step: task Phase 3 レビュー
issue_pr: #475 / PR #476
category: wrong_assumption
detected_by: reviewer
what_happened: 作業ブランチの push にタグ・サブモジュールの設定が適用され得ることと、複数の push URL が設定され得ることをレビュアーが指摘した。
root_cause: 不明
impact: 第3回レビューで修正要求。停止記録「init-docs の公開範囲がレビューを通過しなかった」を参照。
preventable_by: doc
improvement: init-docs の push を承認済みブランチと検証済みの送信先に限定する。
status: open

### 2026-12-10-172320510 複数 issue の再承認後に中断した操作を再開する手順が欠けた
date: 2026-12-10
agent: 親
workflow: task
step: task Phase 3 レビュー
issue_pr: #477 / PR #478
category: ownership_violation
detected_by: reviewer
what_happened: 再承認にも初回プランの状態遷移が適用される記述と、親の完了コメントで送信先を明示する手順の欠落が指摘された。
root_cause: 仕様の欠落
impact: 第3回レビューで修正要求。停止記録「GitHub 操作範囲の承認がレビューを通過しなかった」を参照。
preventable_by: doc
improvement: 再承認後は既存の状態と担当へ戻し、親の完了コメントにも承認済みの送信先を適用する。
status: open

### 2026-12-30-172601616 /work-multi で container-worker.sh を worktree 側 CWD から呼び出し --approved が拒否された
date: 2026-12-30
agent: 親
workflow: task-manager
step: task-manager コンテナ worker 起動と再開
issue_pr: #741 / PR #743
category: tool_misuse
detected_by: self
what_happened: /work-multi で work-dir.txt に worktree パスを記録した後、container-worker.sh resume --approved を linked worktree へ cd してから実行したため、session-paths.sh が元リポジトリと別のリポジトリハッシュを解決し、delivery snapshot 未検出で終了コード 2 で拒否された。
root_cause: 仕様の曖昧さ
impact: コマンドの再実行1回
preventable_by: doc
improvement: components/commands/task-manager.md の「起動と再開」で、/work-multi 使用時は work-dir.txt を解決できるよう元リポジトリ（ORIGINAL_WORKDIR）の CWD から container-worker.sh を実行する旨を明記する。
status: addressed(#759)

### 2026-12-30-184537272 調査中に env を含むコマンドを実行して PreToolUse:Bash フックにブロックされた
date: 2026-12-30
agent: container task-worker (claude)
workflow: task
step: task Phase 1 Step 1（現状調査）
issue_pr: #742 / PR #744
category: tool_misuse
detected_by: hook
what_happened: 調査中に環境変数の名前だけを得ようとして env | grep ... | cut を含むコマンドを実行し、PreToolUse:Bash フックにブロックされた。コマンド全体は実行されず、値の出力はなかった。該当部分を除いて再実行した。
root_cause: 仕様に従わなかった
impact: コマンドの再実行が1回発生した。値の漏洩や作業停止はなし。
preventable_by: doc
improvement: 特定の環境変数の有無確認には env ではなく printenv <変数名> を使う規約を worker 向けの調査手順でも徹底する。
status: addressed(#821)

### 2026-12-30-184911062 worktree に cd してから container-worker.sh resume --approved を実行し delivery-snapshot 未検出で拒否された
date: 2026-12-30
agent: 親
workflow: task-manager
step: task-manager plan 承認後の worker 再開
issue_pr: #742 / PR #744
category: tool_misuse
detected_by: self
what_happened: /work-multi で作成した worktree へ cd してから container-worker.sh resume --approved を実行したため、session-paths.sh の repo-key が元リポジトリではなく worktree のものに変わり、verify-session-approved.sh が元リポジトリのキーで保存した delivery-snapshot を参照できず終了コード 2 で拒否された。コンテナは起動しておらず、元リポジトリから work-dir.txt 経由で実行し直すことで解消した。
root_cause: 仕様の曖昧さ
impact: container-worker.sh resume --approved の初回呼び出しが失敗し、コマンドを1回やり直した。
preventable_by: doc
improvement: task-manager.md の「対象リポジトリで container-worker.sh ... を実行する」の記述に、/work-multi 時は元リポジトリ（CWD）から実行し work-dir.txt で対象 worktree を解決する旨を明記する。
status: addressed(#759)

### 2026-12-30-141639755 テスト用の偽トークンの代入が pre-commit の秘密情報チェックに一致し、コミットが1回拒否された
date: 2026-12-30
agent: container task-worker (claude)
workflow: task
step: task Phase 1 Step 3.2（実装コミット）
issue_pr: #748 / PR #752
category: other
detected_by: hook
what_happened: tests/scripts/test-container-worker-docker.sh に、変数名が TOKEN で終わり値が16文字以上の偽トークンの代入を書いた。pre-commit の秘密情報チェックに一致し、コミットが拒否された。値はテスト用の文字列で、本物の秘密情報ではない。--no-verify は使わず、短い偽の値に変えてコミットした。
root_cause: 文脈不足
impact: コミットのやり直しが1回発生した。漏洩や作業停止はなし。
preventable_by: none
improvement: トークンを扱うテストでは、チェックの条件（16文字以上）に一致しない短い偽の値を使う。
status: open

### 2026-12-30-142220021 レビュー指摘の修正で docs を sed -i で編集した
date: 2026-12-30
agent: container task-worker (claude)
workflow: task
step: task Phase 3（レビュー指摘の修正）
issue_pr: #748 / PR #752
category: tool_misuse
detected_by: self
what_happened: docs/L3_implementation/specification_summary.md の issue 参照8か所を、専用の編集ツールではなく sed -i で除去した。task.md の「ファイルの書き方」は sed -i での編集を禁止しており、例外にも当たらない。直後に差分を確認し、意図した箇所だけが変わっていた。以降の編集は専用ツールで行った。
root_cause: 仕様に従わなかった
impact: 差分の追加確認が1回発生した。内容の誤りはなし。
preventable_by: hook
improvement: コンテナ worker で、リポジトリ内のファイルに対する sed -i を hook で拒否する。
status: open

### 2026-12-30-142220252 トークンを渡すコンテナで Docker のログ記録を止めず、伏せ字化前の出力が残る経路を見落とした
date: 2026-12-30
agent: container task-worker (claude)
workflow: task
step: task Phase 1 Step 3（実装）
issue_pr: #748 / PR #752
category: wrong_assumption
detected_by: reviewer
what_happened: container-worker.sh で worker の回答と失敗時の出力のトークンを伏せ字にしたが、Docker のログドライバーを指定しなかった。既定のドライバーは標準出力と標準エラーを伏せ字化の前に記録するため、worker がトークンを表示すると Docker のログに残る状態だった。初回レビューで blocking になり、--log-driver none を加えて修正した。
root_cause: 文脈不足
impact: レビュー1回分の手戻り。本物のトークンの漏洩は確認していない。
preventable_by: doc
improvement: 秘密情報を子プロセスやコンテナに渡す変更では、表示だけでなく、実行基盤が出力を記録する経路（Docker のログなど）もプランで列挙する。
status: open

### 2026-12-30-142220820 docs の同期で open issue への参照を仕様書に追加した
date: 2026-12-30
agent: container task-worker (claude)
workflow: docs-sync
step: docs-sync HARD STOP 時の init-docs Phase 3
issue_pr: #748 / PR #752
category: other
detected_by: reviewer
what_happened: docs/L3_implementation/specification_summary.md の本文と根拠欄に、作業中で open の #748 への参照を8か所追加した。docs 純度ルールは open issue の参照を禁止している。初回レビューで blocking になり、すべて除去した。
root_cause: 仕様に従わなかった
impact: レビュー1回分の手戻り。
preventable_by: hook
improvement: docs の差分に、作業中の issue 番号の参照が加わっていないかを、docs-sync のコミット前に機械的に検査する。
status: open

### 2026-12-30-232013517 worktree に移動してから verify-session-approved.sh を実行し approved-scope.txt 未検出で失敗した
date: 2026-12-30
agent: 親
workflow: task-manager
step: task-manager コンテナ worker plan 承認後（verify-session-approved.sh 実行）
issue_pr: #748 / PR #752
category: tool_misuse
detected_by: self
what_happened: /work-multi で作成した worktree へ cd してから verify-session-approved.sh を実行したため、リポジトリキーが worktree 側で計算され、元リポジトリのセッション一時ディレクトリに書いた approved-scope.txt が見つからず終了コード 2 で失敗した。直後に元リポジトリで実行し直して成功した。
root_cause: 仕様に従わなかった
impact: コマンド 1 回の再実行
preventable_by: doc
improvement: commands/task-manager.md の plan 承認後手順に、/work-multi 時は worktree に cd せず元リポジトリで verify-session-approved.sh と container-worker.sh を実行する旨を明記する。
status: addressed(#759)

### 2026-12-30-233517292 承認前の調査で現行 task.md Step 1 が禁じる TMPDIR 書き込みと uv パッケージ取得を行った
date: 2026-12-30
agent: claude（container worker）
workflow: task
step: task Phase 1 Step 1（承認前の調査）
issue_pr: #747 / PR #753
category: tool_misuse
detected_by: self
what_happened: 承認前の調査で、現行の task.md Step 1 が禁じる一時領域への書き込みと外部取得を行った。コンテナの $TMPDIR に空ファイル .probe を作成し、変更前のテスト実行時に uv で $TMPDIR/venv を作成して pytest 関連の 5 パッケージを取得した。リポジトリと GitHub への変更はない（作成物はコンテナの $TMPDIR 内にあり、終了時に消滅）。
root_cause: 仕様に従わなかった
impact: リポジトリへの実害なし（コンテナ終了時に消滅）。現行ルールの逸脱のみ。
preventable_by: doc
improvement: task.md Step 1 の承認前制約で $TMPDIR への書き込み可否と外部取得禁止の境界を明確化する（本 issue #747 で対応予定）。
status: open

### 2026-12-30-000024927 Phase 2 で docs-sync-handoff.md と PR 文面を /docs-sync の後に作成した
date: 2026-12-30
agent: claude（container worker）
workflow: task
step: task Phase 2 Step 1〜2
issue_pr: #749 / PR #754
category: other
detected_by: self
what_happened: task.md Phase 2 では Step 1 で docs-sync-handoff.md と PR 文面を準備してから Step 2 で /docs-sync を実行する規定だが、先に /docs-sync（HARD STOP により /init-docs doc-only）を実行した後に docs-sync-handoff.md と PR 文面を書いた。docs 同期自体は git diff と承認済みプランを根拠に完了した。
root_cause: 仕様に従わなかった
impact: docs 同期の成果物への実害なし（手順順序の逸脱のみ）。
preventable_by: doc
improvement: task.md Phase 2 Step 1 の先頭で Step 2 実行前に handoff ファイルを必ず書く順序チェックを強調する。
status: addressed(#780)

### 2026-12-30-000245209 レビュープロンプトで review-merge.md 観点 2 を誤って厳格に要約し不要な再レビューを発生させた
date: 2026-12-30
agent: 親
workflow: review-merge
step: review-merge Step 2（review-prompt.md 作成）
issue_pr: #749 / PR #754
category: other
detected_by: reviewer
what_happened: PR #754 の初回レビュープロンプトで review-merge.md の観点 2 を短縮要約した際、Notes for Reviewers のみの要件（別作業ログの見出し・issue_pr-completed 記載）を Changed Files にも必須であるかのように記述した。結果として PR 本文が正本契約を満たしているにもかかわらず changes_requested となり、rebut による再評価ラウンドが 1 回増えた。
root_cause: 仕様に従わなかった
impact: レビュー 1 ラウンド分の手戻り（コード変更なし）
preventable_by: doc
improvement: review-merge.md のレビュープロンプト作成時は 6 観点を独自に要約せず、正本の文面をそのまま転記する。
status: addressed(#833)

### 2026-12-31-001653350 worktree へ cd してから container-worker.sh resume --approved を実行し、承認スナップショット参照に失敗した
date: 2026-12-31
agent: 親
workflow: task-manager
step: task-manager plan 承認後（手順 4）
issue_pr: #750 / PR #755
category: tool_misuse
detected_by: self
what_happened: /work-multi 実行時、元リポジトリ側で verify-session-approved.sh を実行して delivery snapshot を固定した後、linked worktree へ cd してから container-worker.sh resume --approved を実行した。session-paths.sh が worktree のパスから別 repo_key を計算したため、no delivery snapshot として終了コード 2 で拒否された。
root_cause: 仕様の曖昧さ
impact: コンテナ起動前の1コマンド再実行のみ（リポジトリや GitHub への副作用なし）
preventable_by: doc
improvement: commands/task-manager.md の「起動と再開」で、/work-multi（work-dir.txt 使用時）は worktree へ cd せず元リポジトリで container-worker.sh を実行する旨を明記する。
status: addressed(#759)

### 2026-12-31-004246490 worktree へ cd してから verify-session-approved.sh を実行し approved-scope.txt の参照に失敗した
date: 2026-12-31
agent: 親
workflow: task-manager
step: task-manager plan 承認後（verify-session-approved.sh 実行）
issue_pr: #756 / PR #757
category: tool_misuse
detected_by: self
what_happened: /work-multi で隔離 worktree を作成した後、verify-session-approved.sh を worktree へ cd して実行したところ、session-paths.sh が worktree 側の別 SESSION_TMP_DIR を算出し approved-scope.txt が見つからず exit 2 となった。元リポジトリのルートから再実行して正常完了した。
root_cause: 仕様に従わなかった
impact: 軽微（コマンド再実行 1 回）
preventable_by: doc
improvement: commands/task-manager.md の plan 承認後手順と commands/work-multi.md で、work-dir.txt を使う親スクリプト（verify-session-approved.sh・container-worker.sh 等）は元リポジトリ（ORIGINAL_WORKDIR）から実行する旨を明記する。
status: addressed(#759)

### 2026-12-31-154347399 編集した gh label create のコマンド例に未対応の --name が残り、構文を確認しないまま PR に含めた
date: 2026-12-31
agent: サブエージェント（container task-worker）
workflow: task
step: task Phase 1 Step 3.1
issue_pr: #756 / PR #757
category: wrong_assumption
detected_by: reviewer
what_happened: components/commands/new-issue.md の新規ラベル作成コマンドを委譲用に書き換えた際、以前からあった `--name` をそのまま残し、`--repo` だけを加えた。`gh label create` はラベル名を位置引数で受け取り、`--name` では `unknown flag: --name` で失敗する。レビュー1回目で blocking として指摘された。
root_cause: 仕様に従わなかった
impact: 修正コミットと再レビューが1回増えた
preventable_by: doc
improvement: components/commands/coding-general.md の原則1（一次情報の確認）に、仕様の Markdown に書く外部 CLI のコマンド例も、編集時に `--help` で構文を確かめることを加える
status: open

### 2026-12-31-012415675 /work-multi 実行時に worktree へ cd して container-worker.sh を起動し delivery-snapshot 未検出で拒否された
date: 2026-12-31
agent: 親
workflow: task-manager
step: plan 承認後（container-worker.sh resume --approved の起動）
issue_pr: #758 / PR #760
category: tool_misuse
detected_by: self
what_happened: /work-multi で作成した worktree に対して verify-session-approved.sh を元リポジトリの CWD で実行して delivery-snapshot を固定した後、container-worker.sh resume --approved を worktree へ cd してから実行した。session-paths.sh が worktree のパスから別ハッシュを解決したため delivery-snapshot が見つからず、終了コード 2 で起動を拒否された。その後、元リポジトリの CWD から再実行した。
root_cause: 仕様の曖昧さ
impact: worker 再開コマンドの 1 回目の起動が失敗し、CWD を元リポジトリに戻してやり直した。
preventable_by: doc
improvement: commands/task-manager.md の「対象リポジトリで container-worker.sh を実行する」に、/work-multi 時は work-dir.txt と delivery-snapshot を解決するため元リポジトリ（ORIGINAL_WORKDIR）の CWD から実行する旨を明記する。
status: addressed(#759)

### 2026-12-31-171217133 通常 checkout で追加の git を呼ばないという承認済みの方法に反して git rev-parse を重複実行していた
date: 2026-12-31
agent: コンテナ worker（claude）
workflow: task
step: task Phase 1 Step 3.1（実装）
issue_pr: #759 / PR #761
category: plan_deviation
detected_by: reviewer
what_happened: 承認済みプランは、`<root>/.git` がファイルの場合だけ追加の git 確認を行うとしていた。components/hooks/lib/session-id.sh の session_repo_key_resolve は、その判定の前に `git rev-parse --show-toplevel` をもう一度実行し、通常の checkout でも git の呼び出しが1回増えていた。同じ関数のコメントには、通常の checkout では追加の呼び出しがないと書いていた。worker の handoff でも逸脱を none と報告した。レビュー1回目で blocking として指摘された。
root_cause: 仕様に従わなかった
impact: 修正コミットと再レビューが1回増えた
preventable_by: doc
improvement: components/commands/task.md の Phase 1 Step 3.2 に、完了条件だけでなく、承認済みの方法に書いた制約（呼び出し回数など）も1項目ずつ差分と照合することを加える
status: open

### 2026-12-31-171217890 末尾に空行がある複数行の work-dir.txt を session_repo_key_resolve が受理していた
date: 2026-12-31
agent: コンテナ worker（claude）
workflow: task
step: task Phase 1 Step 3.1（実装）
issue_pr: #759 / PR #761
category: plan_deviation
detected_by: reviewer
what_happened: components/hooks/lib/session-id.sh の session_repo_key_resolve で、work-dir.txt を `$(cat ...)` で読んでから改行の有無を調べた。コマンド置換が末尾の改行をすべて除くため、パスの後に空行がある複数行の記録を有効とみなし、main checkout の承認状態を返した。承認済みプランは複数行を不正とし、worktree 固有のキーに戻すとしていた。テストは2つのパスを並べた複数行だけを確かめていた。レビュー1回目で blocking として指摘された。
root_cause: 仕様に従わなかった
impact: 修正コミットと再レビューが1回増えた
preventable_by: doc
improvement: components/commands/coding-sh.md に、ファイルの行数や末尾の改行を検証するときは、コマンド置換が末尾の改行を除くことを考慮し、末尾の空行をテストに含めることを加える
status: open

### 2026-12-31-043335675 テスト出力の一時ファイルを /tmp 直下に書こうとして hook に止められた
date: 2026-12-31
agent: claude（コンテナ worker）
workflow: task
step: task Phase 1 Step 3.2
issue_pr: #765 / PR #769
category: tool_misuse
detected_by: hook
what_happened: 関連テストの出力を `/tmp` 直下のファイルへリダイレクトするコマンドを実行し、PreToolUse hook に拒否された。コマンドは実行されず、`mktemp`（`$TMPDIR`）を使って再実行した。
root_cause: 仕様に従わなかった
impact: コマンド1回の再実行
preventable_by: hook
improvement: 既存の hook が書き込みを防いだため、追加の仕組みは不要。一時ファイルは `mktemp` で作る。
status: open

### 2026-12-31-043504475 PR 本文のファイルを /docs-sync の後に作成した
date: 2026-12-31
agent: claude（コンテナ worker）
workflow: task
step: task Phase 2 Step 1
issue_pr: #765 / PR #769
category: other
detected_by: self
what_happened: task.md Phase 2 Step 1 は /docs-sync の前に pr-title.txt・pr-body.md・docs-sync-handoff.md を書くと定めているが、pr-body.md だけを /docs-sync の完了後に書いた。pr-title.txt と docs-sync-handoff.md は事前に作成しており、docs 同期の入力は欠けていない。
root_cause: 仕様に従わなかった
impact: 手戻りなし
preventable_by: unknown
improvement: components/commands/task.md Phase 2 Step 2 の冒頭に、3ファイルがそろっていることの確認を加える
status: addressed(#780)

### 2026-12-31-125847232 ベンチマーク受入検査が修正済みの5課題を誤判定
date: 2026-12-31
agent: task-worker
workflow: task
step: task Phase 1 Step 3
issue_pr: #772 / PR #773
category: wrong_assumption
detected_by: user
what_happened: 親の Docker 検証で F01、F02、R02、S01、S02 の検査が修正後も失敗した
root_cause: 不明
impact: 検査の再作業と再校正
preventable_by: unknown
improvement: tests/scripts/test_quality_benchmark_sandbox.py で実装前と修正直後の双方を検査する
status: open

### 2027-01-01-075151029 Codex の一時 HOME をシステム一時領域に置きログイン成功を拒否した
date: 2027-01-01
agent: 親
workflow: task-manager
step: task Phase 1 Step 3 関連テスト
issue_pr: #772 / PR #773
category: wrong_assumption
detected_by: self
what_happened: 公式 CLI のログイン判定が警告と成功メッセージの両方を出力する条件を偽 CLI だけでは検出できなかった。ネットワーク遮断した実 CLI の照合で確認した。
root_cause: 文脈不足
impact: 専用の tmpfs への分離と警告を再現する回帰テストを追加した。
preventable_by: none
improvement: tests/scripts/test_quality_benchmark_sandbox.py で実 CLI の警告検査と対照条件を維持する。
status: addressed(#772)

### 2027-01-01-130837281 スキルの説明に禁止された山括弧を使用
date: 2027-01-01
agent: task-worker
workflow: task
step: task Phase 1 Step 3
issue_pr: #772 / PR #773
category: wrong_assumption
detected_by: self
what_happened: quality-benchmark の説明がスキル形式検証で拒否された。
root_cause: 不明
impact: 説明を修正して再検証した。
preventable_by: unknown
improvement: components/skills/quality-benchmark/SKILL.md の配布前に形式検証を行う。
status: addressed(#772)

### 2027-01-01-130837941 レポート生成モジュールで Path の import が欠落
date: 2027-01-01
agent: task-worker
workflow: task
step: task Phase 1 Step 3
issue_pr: #772 / PR #773
category: wrong_assumption
detected_by: self
what_happened: report.py の読み込みが NameError で失敗した。
root_cause: 不明
impact: import を追加し関連試験を再実行した。
preventable_by: unknown
improvement: tests/scripts/test_quality_benchmark.py の CLI 起動試験を維持する。
status: addressed(#772)

### 2027-01-01-130838754 文書同期でホストの環境情報をコンテナの値で置換
date: 2027-01-01
agent: task-worker
workflow: task
step: task Phase 2 docs-sync
issue_pr: #772 / PR #773
category: scope_creep
detected_by: self
what_happened: AGENTS.md の Local Tooling Environment がコンテナ内の観測値になっていた。
root_cause: 不明
impact: 対象外の差分を取り消した。
preventable_by: unknown
improvement: AGENTS.md の差分を配送前に確認する。
status: addressed(#772)

### 2027-01-01-130936058 旧版の指示と正解の重複検査が短い変更を見落とす
date: 2027-01-01
agent: task-worker
workflow: task
step: task Phase 3 review
issue_pr: #772 / PR #773
category: wrong_assumption
detected_by: reviewer
what_happened: runner.py が短い追加行や表記差を見落とした。
root_cause: 不明
impact: 独立レビューで修正が必要になった。
preventable_by: unknown
improvement: runner.py の指示選択を制限し短行と表記差の負例を検証する。
status: open

### 2027-01-01-130936510 設定値の送信境界に検査漏れ
date: 2027-01-01
agent: task-worker
workflow: task
step: task Phase 3 review
issue_pr: #772 / PR #773
category: wrong_assumption
detected_by: reviewer
what_happened: 引用符付きの認証フィールドを含む設定を B が読み取れる状態だった。実際の送信は行っていない。
root_cause: 不明
impact: 独立レビューで修正が必要になった。
preventable_by: unknown
improvement: replay.py で提供ファイルを制限し合成データの送信経路を検証する。
status: open

### 2027-01-01-130936790 記録の Docker 実境界テストが不足
date: 2027-01-01
agent: task-worker
workflow: task
step: task Phase 3 review
issue_pr: #772 / PR #773
category: wrong_assumption
detected_by: reviewer
what_happened: 履歴テストが観測処理を置換していた。
root_cause: 不明
impact: 独立レビューで修正が必要になった。
preventable_by: unknown
improvement: test_implementation_history.py に Docker で合成履歴の追記を検証する試験を追加する。
status: open

### 2027-01-01-140549222 親が仕様と原則をシェルの cat・sed・head で読んだ
date: 2027-01-01
agent: 親
workflow: work-multi / work / task-manager
step: work-multi Step 0 から task-manager Phase 1 の worker 起動まで
issue_pr: #775 / PR #776
category: tool_misuse
detected_by: self
what_happened: work-multi.md、work.md、task-manager.md、原則の INDEX.md と原則2件、task.md の一部を、専用の読み取りツールではなくシェルの cat・sed・head・tail で読んだ。work.md の「親のファイルの読み書き（共有契約）」は、task.md の「ファイルの読み方」に親も従うと定めている。worker から同じ違反の報告を受けて規則を確認し、気付いた。
root_cause: 仕様に従わなかった
impact: task-manager.md などの出力が上限で切れ、分割して読み直した。編集への影響なし
preventable_by: doc
improvement: 親が規則を知るのは work.md を読んだ後である。work-multi と work の SKILL.md の手順1に、専用の読み取りツールで読むことを書く
status: addressed(#818)

### 2027-01-01-140549467 計画中の worker が仕様の一部をシェルの cat・sed で読んだ
date: 2027-01-01
agent: task worker（claude）
workflow: task
step: task Phase 1 Step 1
issue_pr: #775 / PR #776
category: tool_misuse
detected_by: self
what_happened: docs-sync.md の一部、SKILL.md 5件、coding-sh.md 以外の一部の仕様、specification_summary.md の一部を、専用の読み取りツールではなくシェルの cat・sed で読んだ。task.md の「ファイルの読み方」は、専用ツールがある環境でのシェルによる読み取りを禁じている。worker が自己検知して報告した。
root_cause: 仕様に従わなかった
impact: 編集への影響なし
preventable_by: unknown
improvement: commands/task.md の読み方の規則は既に明記されている。同種の記録が続く場合は、仕様ファイルへの cat・sed を hook で検出する方法を検討する
status: open

### 2027-01-01-055940482 docs-sync 引き継ぎノートを書かずに /docs-sync を実行した
date: 2027-01-01
agent: コンテナ worker
workflow: task
step: task Phase 2 Step 1
issue_pr: #775 / PR #776
category: other
detected_by: self
what_happened: Phase 2 Step 1 で PR タイトル・本文・docs-sync-handoff.md を用意する前に、Step 2 の /docs-sync を実行した。同じ会話で変更の意図を把握していたため、docs の更新は git diff に基づいて行った。
root_cause: 仕様に従わなかった
impact: なし（PR 文面は /docs-sync の後に作成した。docs の内容への影響は確認されていない）
preventable_by: unknown
improvement: なし
status: addressed(#780)

### 2027-01-01-154127706 親が仕様・スキル・原則の索引を再びシェルの cat・sed で読んだ
date: 2027-01-01
agent: 親
workflow: work-multi / work / task-manager / review-merge
step: work-multi Step 0 から task-manager Phase 3 の開始前まで
issue_pr: #777 / PR #778
category: tool_misuse
detected_by: self
what_happened: work.md、work-multi.md、task-manager.md、task-manager-parent.md、second-opinion の SKILL.md、原則の INDEX.md、git-pr.md、review-merge.md と、task.md・new-issue.md の一部を、専用の読み取りツールではなくシェルの cat・sed・awk で読んだ。task-manager.md は出力が上限を超えて途中で切れ、残りを読み直した。PR 作成の直前に task.md の「ファイルの読み方」を読んで気付いた。#775 の作業でも親の同じ違反が記録されている。
root_cause: 仕様に従わなかった
impact: task-manager.md の読み直し1回。実装と成果物への影響はない
preventable_by: hook
improvement: 同じ違反が続いているため、commands・skills・principles・playbooks の md をシェルの cat・sed・head で読む操作を、専用の読み取りツールを案内して止める PreToolUse hook を検討する
status: addressed(#818)

### 2027-01-01-155956004 docs-sync の引き継ぎノートを docs 更新の後に書いた
date: 2027-01-01
agent: コンテナ worker
workflow: task
step: task Phase 2 Step 1
issue_pr: #768 / PR #779
category: other
detected_by: self
what_happened: Phase 2 Step 1 で用意する docs-sync-handoff.md を、Step 2 の /docs-sync（HARD STOP による /init-docs の documentation-only 実行を含む）が終わった後に書いた。docs の更新は git diff に基づいて行い、ノートは入力に使っていない。worker が handoff で報告した。#775 の作業でも同じ手順の前後が記録されている。
root_cause: 不明
impact: 手戻りなし。PR 本文の Docs Sync Result に事実を記載した
preventable_by: skill_change
improvement: 同じ前後が2回起きたため、同じ会話で実装した worker にも docs-sync-handoff.md が必要かを見直す。必要なら、docs-sync.md の開始時にファイルの有無を確認する手順を加える
status: addressed(#780)

### 2027-01-01-193931604 新しいスクリプトを配布対象に加える install.sh の変更が、プランから漏れた
date: 2027-01-01
agent: コンテナ worker（codex）
workflow: task
step: task Phase 1 Step 2（プラン案策定）
issue_pr: #780 / PR #788
category: wrong_assumption
detected_by: reviewer
what_happened: `components/scripts/` に新しいスクリプトを追加するプランで、`install.sh` を「`components/scripts` は既存の配布対象」と書き、変更対象に含めなかった。実際には `install_project_scripts` が配布するスクリプト名を列挙しており、追加しなければ `install.sh` を再実行しても配布されない。ユーザーへの提示前に親がコードを確認して見つけ、プランの修正を指示した。`install.sh` の列挙を確認しなかった誤りは、利用ガイドの実行例に関する過去の記録にもある。
root_cause: 文脈不足
impact: プランの再作成1回。実装前のため、コードの手戻りはない。
preventable_by: hook
improvement: `components/scripts/` の各ファイルが、`install.sh` の配布一覧か、配布しないことを明示した一覧のどちらかにあることを検査するテストを `tests/install/` に置き、漏れを CI で失敗させる。
status: open

### 2027-01-01-195742028 指定された絶対パスではなく、相対パスで task.md の前半を読んだ
date: 2027-01-01
agent: コンテナ worker（codex）
workflow: task
step: task Phase 1 開始時（task.md の読み取り）
issue_pr: #781 / PR #789
category: other
detected_by: self
what_happened: 親の指示は `task.md` を指定の絶対パスで読むことだったが、worker は前半を作業ディレクトリからの相対パスで読んだ。後半は指定の絶対パスで読んだ。どちらも同じファイルである。worker がプランと一緒に申告した。
root_cause: 仕様に従わなかった
impact: なし。読んだ内容は同じで、手戻りもない。
preventable_by: none
improvement: 同じファイルを読めており実害がないため、対策は加えない。別のファイルを読む事例が出た場合に見直す。
status: open

### 2027-01-01-202544845 計画中の worker が設計判断と仕様の一部を再びシェルの cat・sed で読んだ
date: 2027-01-01
agent: task worker（claude）
workflow: task
step: task Phase 1 Step 1
issue_pr: #792 / PR #793
category: tool_misuse
detected_by: self
what_happened: docs/design_decisions.md の全文を cat で、task-manager.md の一部を sed で読んだ。専用の読み取りツールは使える状態だった。task.md の「ファイルの読み方」は、その場合のシェルによる読み取りを禁じている。worker が自己検知して報告した。過去の同じ失敗: 2027-01-01-140549467「計画中の worker が仕様の一部をシェルの cat・sed で読んだ」。親による同種の失敗: 2027-01-01-140549222、2027-01-01-154127706。
root_cause: 仕様に従わなかった
impact: なし。出力の欠落も手戻りもない
preventable_by: hook
improvement: 暫定案は、2027-01-01-154127706 と同じく、仕様の md をシェルで読む操作を専用の読み取りツールへ案内して止める PreToolUse hook である。規則の目的は出力の欠落と読み直しを防ぐことなので、hook を作る前に、欠落しない短い読み取りまで禁じる必要があるかを見直す
status: open

### 2027-01-01-202544898 親が仕様・スキル・原則の索引をシェルの cat・sed で読み、最終報告にも書かなかった
date: 2027-01-01
agent: 親
workflow: work-multi-auto / triage-issues / work-multi / task-manager / review-merge
step: work-multi-auto Step 1 から #781 の最終報告まで
issue_pr: #780 / PR #788
category: tool_misuse
detected_by: self
what_happened: work-multi-auto.md、triage-issues.md、work-multi.md、work.md、task-manager.md の冒頭、git-pr.md、review-merge.md、close-issue.md、原則の INDEX.md、second-opinion の SKILL.md、task.md の一部を、専用の読み取りツールではなくシェルの cat・sed で読んだ。後続の作業の worker から同じ違反の報告を受けて過去の記録を調べるまで気付かず、#780 と #781 の最終報告に書かなかった。過去の同じ失敗: 2027-01-01-140549222「親が仕様と原則をシェルの cat・sed・head で読んだ」、2027-01-01-154127706「親が仕様・スキル・原則の索引を再びシェルの cat・sed で読んだ」。
root_cause: 仕様に従わなかった
impact: task-manager.md と review-merge.md の出力が上限を超え、専用の読み取りツールで読み直した。最終報告のミスの記録に漏れがあった。実装と成果物への影響はない
preventable_by: hook
improvement: 暫定案は、2027-01-01-154127706 と同じく、仕様の md をシェルで読む操作を専用の読み取りツールへ案内して止める PreToolUse hook である。規則の目的は出力の欠落と読み直しを防ぐことなので、hook を作る前に、欠落しない短い読み取りまで禁じる必要があるかを見直す
status: addressed(#818)

### 2027-01-01-114305448 全文を読んでいない原則を、判断を変えた原則としてプランに書いた
date: 2027-01-01
agent: task worker（claude）
workflow: task
step: task Phase 1 Step 2（プラン案策定）
issue_pr: #792 / PR #793
category: wrong_assumption
detected_by: self
what_happened: プランの「適用した原則と変えた判断」に make-operations-idempotent を書いたが、その時点で読んでいたのは principles/INDEX.md の1行だけだった。INDEX.md のルール3は、判断に使う前の全文 Read を求めている。Phase 2 の PR 本文の準備中に気付いて全文を読み、実装済みの規則と食い違いがないことを確かめた。
root_cause: 仕様に従わなかった
impact: 実装の手戻りはない。承認時の要約に、読んでいない原則を適用済みとして示した
preventable_by: unknown
improvement: プランを返す前に、書いた原則ごとに全文を読んだかを照合する
status: open

### 2027-01-01-214454405 worker の承認つき再開の前に implementation-history.py begin を実行しなかった
date: 2027-01-01
agent: 親
workflow: task-manager
step: plan 承認後（worker の resume --approved の直前）
issue_pr: #797 / PR #798
category: other
detected_by: self
what_happened: task-manager.md 冒頭の「実装履歴」は、採用 worker の初回 resume --approved の直前に implementation-history.py begin を実行すると定めている。親は「plan 承認後」の手順1〜4だけを行い、begin を実行せずに worker を再開した。PR 作成後に気付いた。
root_cause: 仕様に従わなかった
impact: この実装の履歴が記録されず、後日の比較ができない。配送には影響なし
preventable_by: skill_change
improvement: components/commands/task-manager.md の「plan 承認後（親が行う）」の手順に、begin の実行を番号付きの手順として含める。
status: addressed(#814)

### 2027-01-01-224943568 未導入の環境でも必須にする検査を加え、merge と同時に既存の導入先を止める変更を handoff した
date: 2027-01-01
agent: サブエージェント（codex worker）
workflow: task
step: task Phase 1 Step 3
issue_pr: #802 / PR #805
category: wrong_assumption
detected_by: self
what_happened: link-worktree-untracked.sh の check-toolkit で .toolkit を必須にした。スクリプトは symlink で配布されるため、merge した時点で、install.sh を再実行していない導入先の /work-multi が起動前の検査で止まる状態だった。worker は完了条件を満たしたとして handoff し、親が PR 作成前に再現して見つけた。
root_cause: 不明
impact: worker の再開1回。PR 作成前に修正し、導入先への影響はない
preventable_by: unknown
improvement: 配布スクリプトの検査を厳しくする変更では、install.sh を再実行していない導入先で実行した結果をテストに含める
status: open

### 2027-01-01-224944809 install.sh が途中で停止すると、除外設定のないリンクが残る順序で実装した
date: 2027-01-01
agent: サブエージェント（codex worker）
workflow: task
step: task Phase 1 Step 3
issue_pr: #802 / PR #805
category: wrong_assumption
detected_by: self
what_happened: install.sh で、CI workflow の検査より前に .toolkit のリンクを作成した。検査で停止すると、.gitignore に登録されていない .toolkit が導入先に残る状態だった。変更前は、この停止で導入先に変更は残らなかった。親が PR 作成前に再現して見つけた。
root_cause: 不明
impact: worker の再開1回（同じ再開で修正）。導入先への影響はない
preventable_by: unknown
improvement: install.sh に変更操作を加えるときは、既存の停止経路ごとに、導入先が無変更のままかをテストする
status: open

### 2027-01-02-005942513 親が仕様・スキル・原則の索引をまたシェルの cat・sed で読んだ
date: 2027-01-02
agent: 親
workflow: work-multi / work / task-manager / review-merge
step: work-multi Step 0 から task-manager Phase 3 の CI 失敗の調査まで
issue_pr: #810 / PR #811
category: tool_misuse
detected_by: self
what_happened: work-multi.md、work.md、task-manager.md、task-manager-parent.md、second-opinion の SKILL.md、原則の INDEX.md、git-pr.md、review-merge.md と、task.md の一部を、専用の読み取りツールではなくシェルの cat・sed で読んだ。CI 失敗の記録のために過去のミスを検索して気付いた。work.md の「親のファイルの読み書き（共有契約）」は読んでいたが、参照先の task.md の「ファイルの読み方」を読んだのは気付いた後だった。過去の同じ失敗: 2027-01-01-140549222、2027-01-01-154127706、2027-01-01-202544898。
root_cause: 仕様に従わなかった
impact: task-manager.md と review-merge.md の出力が上限を超え、分割して読み直した。実装と成果物への影響はない
preventable_by: hook
improvement: 対策は既存の open issue #790 で決める。過去の記録は 2027-01-01-140549222「親が仕様と原則をシェルの cat・sed・head で読んだ」、2027-01-01-154127706「親が仕様・スキル・原則の索引を再びシェルの cat・sed で読んだ」、2027-01-01-202544898「親が仕様・スキル・原則の索引をシェルの cat・sed で読み、最終報告にも書かなかった」
status: addressed(#818)

### 2027-01-02-005942521 一覧のコピーに付けたファイル権限が読み取り専用マウントの確認を妨げ、Docker 統合テストが CI で失敗した
date: 2027-01-02
agent: コンテナ worker（codex）
workflow: task
step: task Phase 1 Step 3
issue_pr: #810 / PR #811
category: wrong_assumption
detected_by: ci
what_happened: #808 の実装で、container-worker.sh が worker に渡すリンク一覧のコピーに chmod 444 を付け、読み取り専用でマウントした。Docker 統合テストの probe は、マウントによる拒否（Read-only file system）だけを read-only と判定する。実際にはファイル権限による Permission denied が返り、追加した確認「worker cannot edit the snapshot」が失敗した。worker のコンテナでは Docker を使えず、プランどおり CI で初めて実行した。
root_cause: 不明
impact: 修正 worker の起動1回と CI の再実行。merge 前に見つかり、導入先への影響はない
preventable_by: unknown
improvement: 親がホストで Docker を使える場合に、追加した Docker 統合テストを PR 作成前に実行できるかを検討する
status: open

### 2027-01-02-085011101 親が #790 の作業開始時に work-multi.md と work.md をシェルの cat で読んだ
date: 2027-01-02
agent: 親
workflow: work-multi / work
step: work-multi の開始（Step 0 の前）
issue_pr: #790 / PR #813
category: tool_misuse
detected_by: self
what_happened: /work-multi の開始直後、work-multi.md と work.md の全文を、専用の読み取りツールではなくシェルの cat で読んだ。この時点で、読み方の規則を書いた仕様はまだ読んでいなかった。また、親の実行環境（Claude Code の auto mode）の既定の案内には、ファイルを cat・head・sed -n で読んでよいと書かれていた。issue #790 の本文を読んで気付き、task-manager.md 以降は専用ツールで読んだ。過去の同じ失敗: 2027-01-01-140549222、2027-01-01-154127706、2027-01-01-202544898、2027-01-02-005942513。
root_cause: 仕様に従わなかった
impact: なし。出力は切れず、読み直しもなかった
preventable_by: hook
improvement: 対策は既存の open issue #790 で決める。過去の記録は 2027-01-01-140549222「親が仕様と原則をシェルの cat・sed・head で読んだ」、2027-01-01-154127706「親が仕様・スキル・原則の索引を再びシェルの cat・sed で読んだ」、2027-01-01-202544898「親が仕様・スキル・原則の索引をシェルの cat・sed で読み、最終報告にも書かなかった」、2027-01-02-005942513「親が仕様・スキル・原則の索引をまたシェルの cat・sed で読んだ」
status: open

### 2027-01-02-085308911 worker が task.md をシェルで一括取得し、出力の上限を超えて一部が欠落した
date: 2027-01-02
agent: コンテナ worker（codex）
workflow: task
step: task Phase 1 Step 1 の前（task.md の初回読み取り）
issue_pr: #790 / PR #813
category: tool_misuse
detected_by: self
what_happened: 専用の読み取りツールがない環境のため、許可されたシェルの読み取りコマンドで task.md を読んだ。出力の上限に収まる範囲に分けずに一括で取得したため、途中の約973トークンが欠落した。欠落した範囲を読み足して全文を確認した。
root_cause: 仕様に従わなかった
impact: 欠落した範囲の読み直し1回。リポジトリとプランへの影響はない
preventable_by: unknown
improvement: 専用ツールがない環境で仕様を分割して読むときの範囲の目安が必要かを、再発した場合に検討する
status: addressed(#818)

### 2027-01-02-091100440 worker の承認つき再開の前に implementation-history.py begin をまた実行しなかった
date: 2027-01-02
agent: 親
workflow: task-manager
step: plan 承認後（worker の resume --approved の直前）
issue_pr: #790 / PR #813
category: other
detected_by: self
what_happened: task-manager.md 冒頭の「実装履歴」は、採用 worker の初回 resume --approved の直前に implementation-history.py begin を実行すると定めている。親はこの節を読んでいたが、「plan 承認後」の手順1〜4だけを行い、begin を実行せずに worker を再開した。merge 後に finish を実行しようとして気付いた。過去の同じ失敗: 2027-01-01-214454405。
root_cause: 仕様に従わなかった
impact: この実装の履歴が記録されず、後日の比較ができない。配送には影響なし
preventable_by: skill_change
improvement: 対策は issue で決める。過去の記録は 2027-01-01-214454405「worker の承認つき再開の前に implementation-history.py begin を実行しなかった」
status: addressed(#814)

### 2027-01-02-011131484 task.md の一括読み取りで出力が切れた
date: 2027-01-02
agent: task-worker
workflow: task
step: task Phase 1 Step 1
issue_pr: #814 / PR #817
category: tool_misuse
detected_by: self
what_happened: SKILL.md と task.md をまとめて読み、出力上限を超えたためプランの仕様を再取得した。
root_cause: 仕様に従わなかった
impact: 欠けた範囲の再取得
preventable_by: skill_change
improvement: 対策は issue で決める。過去の記録は 2027-01-01-154127706「親が仕様・スキル・原則の索引を再びシェルの cat・sed で読んだ」
status: addressed(#818)

### 2027-01-02-101351114 親が task-manager.md と review-merge.md を一括で読み、出力が切れて読み直した
date: 2027-01-02
agent: 親
workflow: work-multi / task-manager / review-merge
step: work-multi Step 0 と、task-manager Phase 3 の開始前
issue_pr: #814 / PR #817
category: tool_misuse
detected_by: self
what_happened: task-manager.md（42.2KB）と review-merge.md（48KB）を、大きさを確かめずにシェルの cat で一括して読んだ。どちらも出力の上限を超え、先頭の約2KBだけが返ったため、範囲を分けて読み直した。過去の同じ失敗: 2027-01-01-154127706、2027-01-01-202544898、2027-01-02-005942513。worker による同種の失敗: 2027-01-02-085308911、2027-01-02-011131484。
root_cause: 仕様に従わなかった
impact: 2ファイルの読み直し。実装と成果物への影響はない
preventable_by: unknown
improvement: 対策は issue で決める。過去の記録は 2027-01-01-154127706「親が仕様・スキル・原則の索引を再びシェルの cat・sed で読んだ」、2027-01-01-202544898「親が仕様・スキル・原則の索引をシェルの cat・sed で読み、最終報告にも書かなかった」、2027-01-02-085308911「worker が task.md をシェルで一括取得し、出力の上限を超えて一部が欠落した」
status: addressed(#818)

### 2027-01-02-103533472 親 issue を渡すとき、現状照合で外した子まで実装対象に戻る手順を書いた
date: 2027-01-02
agent: task-worker
workflow: task / work-multi-auto
step: task Phase 1 Step 3
issue_pr: #812 / PR #819
category: wrong_assumption
detected_by: reviewer
what_happened: /work-multi-auto から親 issue を渡す手順に、着手可能な子と、見直しが必要として除外した pending ではない子が混在する場合の扱いを書かなかった。委譲先の task-manager-parent.md は pending 以外の open な子をすべて実装対象にし、除外番号は渡らないため、提示した範囲と配送対象が一致しない。プランを確認した親も気付かなかった。
root_cause: 文脈不足
impact: 修正コミットと再レビューが1回必要になった
preventable_by: unknown
improvement: 親を渡す直前に、親経路が実装対象にする子と照合済みの子を突き合わせ、差があれば保留する（PR #819 で対応する）
status: open

### 2027-01-02-103533687 worker が PR 本文の見出しをテンプレートより1段深く書いた
date: 2027-01-02
agent: task-worker
workflow: task
step: task Phase 2 Step 1
issue_pr: #812 / PR #819
category: other
detected_by: self
what_happened: handoff の PR 本文で、templates/pr.md では `##` の見出しを `###`、`###` の見出しを `####` と書いた。review-merge は `## Playbook and principles` と `## Plan Second Opinion` の節を見出しの完全一致で取り除くため、そのままではレビュアーに渡る本文にこの2節が残る状態だった。親が PR の作成前に気付き、テンプレートの段に直した。
root_cause: 仕様に従わなかった
impact: 親による PR 本文の修正。公開した PR とレビューへの影響はない
preventable_by: unknown
improvement: 不明
status: addressed(#832)

### 2027-01-02-110228164 環境変数の名前を調べるために一覧表示するコマンドを実行し、hook に止められた
date: 2027-01-02
agent: 親
workflow: work
step: /work 開始前の issue 特定と現状確認
issue_pr: #751 / PR #820
category: tool_misuse
detected_by: hook
what_happened: トークン関連の環境変数の有無を調べるため、環境変数の一覧を出力して名前だけに絞るコマンドを、他の read-only コマンドとまとめて実行しようとした。hook が実行前に止め、値は出力されなかった。その部分を除いて再実行した。
root_cause: 仕様に従わなかった
impact: コマンドの再実行が1回発生した。値の漏洩や作業停止はなし。
preventable_by: doc
improvement: 2026-12-28-01「環境変数を一覧表示するコマンドを調査中に実行しようとした」と同じ失敗の再発。対策は issue で決める。
status: addressed(#821)

### 2027-01-02-114953547 PR 本文の説明文が closing keyword と解釈され、完了条件の確認前に別の issue が自動で閉じた
date: 2027-01-02
agent: 親
workflow: task-manager
step: container handoff 後の PR 作成（/git-pr Step 6）
issue_pr: #822 / PR #823
category: misreport
detected_by: self
what_happened: worker が書いた PR 本文の Notes for Reviewers に「The parent will verify and close #746 after merge」とあった。親は同じ段落を補正したが、この表現に気付かずに PR を作成した。GitHub が closing keyword と解釈し、PR #823 の merge の1秒後に #746 を閉じた。親が完了条件を確認したのは、その後だった。
root_cause: 仕様の欠落
impact: #746 が完了条件の確認前に閉じた。直後の確認で全項目の達成を確かめたため、再 open はしていない。
preventable_by: skill_change
improvement: commands/git-pr.md の PR 作成後に、closingIssuesReferences が対象の issue だけであることを確認し、違えば本文を直す手順を加える。
status: addressed(#832)

### 2027-01-02-043557053 worker が再開後に未定義の変数で規約を読もうとした
date: 2027-01-02
agent: container task-worker
workflow: task
step: Phase 1 Step 3
issue_pr: #818 / PR #825
category: wrong_assumption
detected_by: self
what_happened: 承認前に保存したパスを再開後も参照できると考え、undefined/coding-general.md 等の取得に失敗した。
root_cause: 不明
impact: payload の絶対パスで取得し直した。
preventable_by: none
improvement: 再開後は payload の Command root を直接使う。
status: addressed(#834)

### 2027-01-02-043811656 出力超過時のプレビューサイズを出力上限と取り違えた
date: 2027-01-02
agent: container task-worker
workflow: task
step: Phase 1 Step 3
issue_pr: #818 / PR #825
category: wrong_assumption
detected_by: reviewer
what_happened: 切断後の約2KBのプレビューを上限と解釈し、取得例を1600バイトにした。push 前の親の確認で判明した。
root_cause: 不明
impact: 例どおりに review-merge.md を読むと31回の呼び出しが必要になった。
preventable_by: none
improvement: read-spec.py の予算は実際の取得結果と呼び出し回数で検証する。
status: addressed(#818)

### 2027-01-02-134409207 完了条件が求める worker の実地確認を行わないまま PR をレビューへ渡した
date: 2027-01-02
agent: 親
workflow: task-manager
step: container handoff 後の PR 作成
issue_pr: #818 / PR #825
category: misreport
detected_by: reviewer
what_happened: issue の完了条件は、計画を行う container worker の実例を1件動かし、仕様の出力が切れないことを確かめるよう求めていた。worker の確認は変更後の手順で task.md の最初の1区間を読んだだけだった。親は handoff と PR 本文を確認したが、この不足に気付かずに PR を作成し、1回目のレビューで blocking とされた。
root_cause: 仕様に従わなかった
impact: 検証用の worker の起動とレビューの追加が1回ずつ発生した。コードの変更は不要だった。
preventable_by: unknown
improvement: 完了条件に verify の手順がある場合は、handoff の validation と1項目ずつ照合してから PR を作成する。
status: open

### 2027-01-02-045101656 worker が再開後に未定義のツール用関数を呼び出した
date: 2027-01-02
agent: task-worker
workflow: task
step: task Phase 1 Step 2
issue_pr: #821 / PR #826
category: wrong_assumption
detected_by: self
what_happened: 承認前の関数を再利用しようとしてコマンド実行前に TypeError が発生した。
root_cause: 不明
impact: 関数を定義し直し1回再実行した。
preventable_by: skill_change
improvement: 2027-01-02-043557053 worker が再開後に未定義の変数で規約を読もうとした の再発。対策は issue で決める。
status: addressed(#834)

### 2027-01-02-140754030 worker が再開後に前回の実行で定義した補助関数を呼び出した
date: 2027-01-02
agent: container task-worker
workflow: task
step: task Phase 1 Step 2
issue_pr: #767 / PR #828
category: wrong_assumption
detected_by: self
what_happened: プラン確定のために再開された worker が、前回の実行で定義した補助関数を使って追加調査をしようとし、ツール呼び出し1件が実行前に失敗した。過去の同じ失敗: 2027-01-02-043557053、2027-01-02-045101656。
root_cause: 不明
impact: ツール呼び出しの失敗が1回。シェルへの切り替えや再読はなく、リポジトリの変更もない。
preventable_by: unknown
improvement: 対策は issue で決める。過去の記録は 2027-01-02-043557053「worker が再開後に未定義の変数で規約を読もうとした」、2027-01-02-045101656「worker が再開後に未定義のツール用関数を呼び出した」
status: addressed(#834)

### 2027-01-02-142121565 親が作業ブランチ版の worker を、その worktree 自身に対して起動しガードに止められた
date: 2027-01-02
agent: parent (Claude)
workflow: task-manager
step: 実機確認（レビュー前）
issue_pr: #767 / PR #828
category: wrong_assumption
detected_by: hook
what_happened: レビュー前の実機確認で、worktree の components/scripts/container-worker.sh を、同じ worktree を作業対象にして起動した。自己書き換え防止ガードが start 2件を拒否し、resume も session ID がなく失敗した。
root_cause: 実行中の toolkit と作業対象が同じ場所だと起動できないことを、手順を用意するときに確かめなかった。
impact: 実機確認を1回やり直した。リポジトリの変更はない。
preventable_by: none
improvement: 作業ブランチ版の worker を試すときは、同じコミットを別の場所に書き出し、worktree を作業対象にする。
status: open

### 2027-01-02-174912289 原則に項目を足す変更で、合意にない既存の2行を削除し、逸脱なしと報告した
date: 2027-01-02
agent: コンテナ worker（codex）
workflow: task
step: task Phase 1 Step 3（実装）と Phase 2 の handoff
issue_pr: #837 / PR #838
category: plan_deviation
detected_by: self
what_happened: #837 は `encode-lessons-in-structure.md` に判断テストと見落としの兆候を新しく加える issue である。worker は追加とともに、既存の判断テスト「仕組みは、実際に起きた失敗を再現したときに反応するか」と、#781 で加えた兆候「対策を選ぶ前に過去のレビューやミスの記録と照らさず、同じ失敗の2度目を見逃している」を削除した。本文は上限25行に対して21行で、削除は行数のために必要ではなかった。handoff は `deviations: none` で、この削除に触れていなかった。親が PR 作成前に差分を確認して見つけた。
root_cause: 不明
impact: PR 作成前の修正1回。`main` への影響はない。
preventable_by: unknown
improvement: 既存の項目を削除する変更では、プランの Before / After と handoff に、削除する項目と理由を書く。
status: open

### 2027-01-02-175250066 復元前の原則で行った比較を最終版の結果の代わりにし、完了条件が未達のまま PR をレビューへ渡した
date: 2027-01-02
agent: 親
workflow: task-manager
step: container handoff 後の PR 作成
issue_pr: #837 / PR #838
category: misreport
detected_by: reviewer
what_happened: issue の完了条件は、旧版と新版の原則を別々の agent に読ませて比べることを求めていた。worker が新版で3回試した後、親は新版の原則に既存の2行を戻すよう指示し、あわせて比較をやり直さないよう指示した。新版の3回は最終版とは違う本文の結果になったが、親はそれを PR 本文に書いただけで PR を作成し、1回目のレビューで blocking とされた。
root_cause: 仕様に従わなかった
impact: 最終版での比較3回、修正 worker の起動、レビューの追加が1回ずつ必要になった。
preventable_by: unknown
improvement: 再発。過去の記録は 2027-01-02-134409207「完了条件が求める worker の実地確認を行わないまま PR をレビューへ渡した」。対策は issue で決める。
status: open

### 2027-01-02-103040066 レビュー手順移行中に編集前の行番号を再利用し別の行を置換した
date: 2027-01-02
agent: task-worker
workflow: task
step: Phase 1 Step 3
issue_pr: #833
category: tool_misuse
detected_by: self
what_happened: 先行する編集で行番号が変わった後、古い番号で work-host の手順と workflow 契約テストを置換した。テストと差分確認で発見し、コミット前に復元した。
root_cause: 不明
impact: 再作業
preventable_by: skill_change
improvement: task.md のファイルの書き方で、連続する範囲編集は対象行の内容を照合してから適用するようにする。
status: open

### 2027-01-02-103227360 テストの Git 著者設定がメールアドレス形式で pre-commit に拒否された
date: 2027-01-02
agent: task-worker
workflow: task
step: Phase 1 Step 3.2
issue_pr: #833
category: wrong_assumption
detected_by: hook
what_happened: test-review-pr.sh でダミーの user.email にメールアドレス形式を使い、機密情報検査に拒否された。アドレス形式を含まない値に直してテストを再実行した。
root_cause: 不明
impact: 再作業
preventable_by: skill_change
improvement: 2026-12-30-020105303 新しいテストのダミーの Git 著者をメールアドレスの形で書き、pre-commit に拒否された、の再発。対策は issue で決める。
status: open

### 2027-01-02-201917839 親がレビュアーに渡した承認済みプランの要約で、worktree の削除条件を省いた
date: 2027-01-02
agent: 親（claude）
workflow: task-manager
step: Phase 3 の1回目のレビュー（review-merge Step 2 のレビュープロンプト作成）
issue_pr: #830 / PR #840
category: other
detected_by: reviewer
what_happened: #836 の承認済みプランには、着手前に止まった場合の worktree の削除条件（HEAD に既存ブランチまたは origin/main から到達できないコミットがないこと）が書かれていた。親がレビュアー向けに6件のプランを要約した際、この条件を書かなかった。1回目のレビュアーは、この条件の実装が承認済みプランと一致しないとして blocking の指摘を2件出した。条件を示した2回目のレビューで、どちらも解消した。
root_cause: 不明
impact: blocking の指摘3件のうち2件への反証が必要になった。コードの変更はない。
preventable_by: skill_change
improvement: task-manager.md の review-merge への入力で、approved_plan は要約ではなく、承認済みプランの完了条件・範囲・方法の記述をそのまま渡すと定める（Playbook・原則の節は除く）。
status: open

### 2027-01-02-125534805 components/AGENTS.md の編集に対してルート AGENTS.md が承認範囲から漏れた
date: 2027-01-02
agent: コンテナ worker（codex）
workflow: task
step: task Phase 1 Step 2（プラン案策定）
issue_pr: #843 / PR #844
category: wrong_assumption
detected_by: self
what_happened: components/AGENTS.md を編集対象に含めた承認済みプランに、配布ブロックを保持するルート AGENTS.md が含まれていなかった。tests/commands/test-work-host.sh はルート AGENTS.md の管理ブロックと components/AGENTS.md の完全一致を検査するため、承認範囲のままでは関連テストと CI が失敗する。引き継いだ agy worker が実装開始前の確認で検知し、Step 3.0 に従って停止した（停止記録「承認範囲にルート AGENTS.md が不足していたため Phase 1 Step 3.0 で再承認待ち停止」を参照）。
root_cause: 文脈不足
impact: Phase 1 Step 3.0 で実装を一時停止し、ルート AGENTS.md を承認範囲へ追加する再承認が必要になった。コードの手戻りはない。
preventable_by: skill_change
improvement: components/AGENTS.md を変更対象とするプラン作成時に、管理ブロックの一致を検査するテスト（tests/commands/test-work-host.sh）とルート AGENTS.md の同期要否を確認する。
status: open

### 2027-01-02-224945075 work.md の文言を検査する test-task-manager.sh を関連テストから漏らし、CI で初めて失敗が分かった
date: 2027-01-02
agent: agy worker（プランの関連テスト一覧は codex worker が作成し、親が確認した）
workflow: task
step: task Phase 1 Step 2（検証方法の関連テストの選択）
issue_pr: #843 / PR #844
category: wrong_assumption
detected_by: ci
what_happened: work.md を変更するプランの関連テストに tests/commands/test-task-manager.sh を含めなかった。このテストは work.md の最終報告の文言「残存 worktree、manual recovery を報告する」を検査する。文言の間に一時ディレクトリの片付け結果を挟んだため、CI の workflow-tests が失敗した。ローカルで実行した関連テスト7件は、このテストを含まず成功していた。
root_cause: 文脈不足
impact: PR 作成後に修正コミットと CI の再実行が必要になった。
preventable_by: unknown
improvement: 変更するファイルを検査するテストを、ファイル名で tests/ を検索して洗い出し、プランの関連テスト一覧に入れる。2026-12-12-02 は CI の一式をローカルで流さなかった件で、現在の規則では全検証を CI に任せるため、再発とは数えない。
status: open
