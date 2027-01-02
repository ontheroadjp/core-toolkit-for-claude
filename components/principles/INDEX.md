# 原則と Playbook の索引

進め方（Playbook）と設計判断の基準（原則）の正本。選び方と運用規則はここだけに書く。

## 使う場面

| 場面 | 使うもの | 判断の残し方 |
|---|---|---|
| `/task` Phase 1（Step 1〜3） | 該当する Playbook と原則 | 内部プランと PR 本文に書く（ルール4） |
| `/task` Phase 3 の修正 | 指摘や CI 失敗の修正に該当する原則 | `task.md` の Phase 3 に従う |
| `/task-manager` の委譲・プランの比較と統合 | 作業に該当する原則 | `second-opinion` スキルに従い、最終プランに反映する |
| `/review-merge` のレビュー | PR の差分に該当する原則 | `review-merge.md` の判定フォーマットに従う |
| `/mtg` の提案・見解 | 論点に該当する原則 | `mtg.md` の Step 2 に従う |

## 運用ルール

1. **優先順位**: 確認済みのユーザー指示 > 必ず守る制約（L0・セキュリティ・`commands/coding-*.md`） > 原則 > 曖昧な issue の実装メモ・暗黙の慣習。承認ゲート、L0 の直接編集禁止、セキュリティ・プライバシーの指摘は、この順位では解除されない。issue の明確な完了条件と承認済みの範囲は「曖昧な実装メモ」ではなく、ルール5で守る。
2. **選ぶ**: 発動条件に当てはまる原則だけを選ぶ。Phase 1 では、当てはまる Playbook もすべて選ぶ。当てはまらないものは読まない。`playbooks/*.md` や `principles/*.md` のようなワイルドカード指定や一括読みは禁止し、選んだファイルだけを名前で指定して読む。作業中に別の条件が当てはまったら、その時点で加える。
3. **全文 Read**: 選んだ Playbook と原則は、判断に使う前にファイルを全文 Read する。この一覧の1行だけを根拠にしない。同じ会話で読んだこの索引・Playbook・原則は再読しない（変更された場合と、内容が会話に残っていない場合を除く）。
4. **記録**: Phase 1 では、内部プランに、使った Playbook とそれぞれの理由（1行）、適用した原則とそれぞれが変えた判断を書く。PR 本文にも同じ内容を、PR テンプレートの「Playbook and principles」の形式で残す。効果を後から集計し、見直すためである。どちらにも、読んだだけの原則や、判断を変えなかった原則は書かない。
5. **範囲**: 原則は承認範囲を広げる理由にならない。承認済みの方法・範囲・完了条件を変える必要があれば、Phase 1 では `task.md` の Step 3.0 に従って再承認を得て、Phase 3 では `hold` として停止する。今回の目的に不要な改善は、別 issue として提案する。
6. **原則どうしの衝突**: issue の完了条件を満たす最小の変更を選び、Phase 1 では理由を内部プランに残す。
7. **指示との衝突**: ユーザーの指示や issue の記述が該当する原則とぶつかる場合は、黙って従わず、懸念と原則に基づく代案を示す。ユーザーがそれを踏まえて明示的に確認した場合だけ指示を優先し、ユーザー決定事項として記録する。確認済みの決定は蒸し返さない。ユーザーに直接確認できない worker は、親へ返して確認を待つ。

## Playbook の選択（Phase 1 のみ）

Playbook は、`task.md` の基本 ToDo に手順を差し込むモジュールである。主と補助の区別はない。当てはまる Playbook をすべて選び、組み合わせて使う。Playbook が働くのは `task.md` の Phase 1 Step 1〜3 の内側だけである。承認ゲート、コミットの規則、Phase 2 以降は `/task` が所有し、Playbook では変えない。

| Playbook | 発動条件 |
|---|---|
| [`bugfix.md`](../playbooks/bugfix.md) | 期待と違う既存の振る舞いを直す |
| [`feature.md`](../playbooks/feature.md) | 新しい振る舞いを加える、または仕様を変える |
| [`refactoring.md`](../playbooks/refactoring.md) | 振る舞いを変えずに構造を変える |
| [`general.md`](../playbooks/general.md) | 上のどれにも当てはまらない（設定、CI、依存更新、指示文、文言など） |
| [`investigation.md`](../playbooks/investigation.md) | 探索: 変更する仕組み、経緯、置き場所が不確かで、プランの根拠が足りない |
| [`prototype.md`](../playbooks/prototype.md) | 探索: 設計の分岐が、コードや記録を読んでも決まらず、動かせば決まる |

- `general.md` は、`bugfix.md`・`feature.md`・`refactoring.md` のどれにも当てはまらない場合だけ選ぶ。
- 探索のためのモジュールは、どの Playbook とも自由に組み合わせられる。作業の途中で加えてもよい。`investigation.md` と `prototype.md` がこれに当たり、変更の種類を表す Playbook に加えて使い、単独では選ばない。
- 同じ手順が複数の Playbook にある場合は、ToDo とプランのタスクリストに1度だけ書く。
- 選んだファイルが未導入で読めない場合は、残りの Playbook で続け、`install.sh` の再実行が必要なことを内部プランと最終報告に書く。

## 原則の発動条件

### 設計

| 原則 | 発動条件 |
|---|---|
| [`foundational-thinking.md`](foundational-thinking.md) | 新しいロジック・集計・変換を書く前に、データの形、入出力の契約、土台を決める |
| [`model-the-domain.md`](model-the-domain.md) | 状態を持つロジックを書く。分岐が多い、同じ形の前提が複数ファイルにある |
| [`boundary-discipline.md`](boundary-discipline.md) | 入力検証、エラー処理、外部やフレームワークとの接続を書く |
| [`type-system-discipline.md`](type-system-discipline.md) | 型や関数のシグネチャを決める |
| [`redesign-from-first-principles.md`](redesign-from-first-principles.md) | 既存の設計に新しい要件を組み込む |
| [`exhaust-the-design-space.md`](exhaust-the-design-space.md) | コードベースに前例のない設計や UI を決める |
| [`experience-first.md`](experience-first.md) | 利用者が触れる画面・CLI・出力などの振る舞いや、どの機能を含めるかを決める |
| [`make-operations-idempotent.md`](make-operations-idempotent.md) | 再実行、中断、再試行がありうる操作を作る |
| [`separate-before-serializing-shared-state.md`](separate-before-serializing-shared-state.md) | 複数のプロセス、または稼働中のサービスと検証処理が、同じファイル・出力ディレクトリ・ブランチ・状態に書き込む可能性がある |
| [`least-privilege-and-separation.md`](least-privilege-and-separation.md) | ワーカー、サブエージェント、CLI、バッチ、API 連携など、副作用や認証情報を扱う境界を設計する |

### 変更の進め方

| 原則 | 発動条件 |
|---|---|
| [`subtract-before-you-add.md`](subtract-before-you-add.md) | 追加・整理・書き直しの順序を決める |
| [`laziness-protocol.md`](laziness-protocol.md) | 差分の大きさを決める。抽象や層を足したくなった |
| [`migrate-callers-then-delete-legacy-apis.md`](migrate-callers-then-delete-legacy-apis.md) | 呼び出し元が残っている内部 API や名前を置き換える |
| [`minimize-reader-load.md`](minimize-reader-load.md) | 構造を整理する。処理の流れを追いにくい |
| [`build-the-lever.md`](build-the-lever.md) | 自明でない一括編集、移行、分析、確認を行う |
| [`sequence-verifiable-units.md`](sequence-verifiable-units.md) | 複数の手順からなる変更、移行、似た編集の繰り返しを進める |
| [`guard-the-context-window.md`](guard-the-context-window.md) | 大きな出力や長いファイル、多数のファイルを読む |
| [`curate-principles.md`](curate-principles.md) | 原則、ルール、ガイドライン、`AGENTS.md`、L0 などを追加・編集する |

### 不具合と検証

| 原則 | 発動条件 |
|---|---|
| [`fix-root-causes.md`](fix-root-causes.md) | 不具合の原因を調べる、直す |
| [`attack-the-premise.md`](attack-the-premise.md) | 同じ前提の修正が2回失敗した |
| [`test-behavior-not-implementation.md`](test-behavior-not-implementation.md) | テストを書く、直す、残すかを決める |
| [`prove-it-works.md`](prove-it-works.md) | 完了を判断する（すべての作業で適用） |
| [`encode-lessons-in-structure.md`](encode-lessons-in-structure.md) | 規則や手順を文章で足す・改める、または同じ注意や指摘が2度目である |

## 出典

次の2つの原則を除く Playbook と原則は [backnotprop/pstack](https://github.com/backnotprop/pstack)（上流は cursor/plugins の pstack、MIT License）を参考に、この toolkit の承認・工程の契約に合わせて書き直した。著作権表示とライセンス全文は同じディレクトリの `LICENSE-pstack` にある。

`curate-principles.md` と `least-privilege-and-separation.md` は pstack に由来しない、この toolkit 独自のものである。
