# Playbook: Feature — 新しい振る舞いを加える

最初に完成形を決め、最小の形で届ける。継ぎ足しで動かすことを、完成とみなさない。

## 調査と計画（Step 1〜2）
1. 影響する仕組みを入口から出口までたどる。データの流れ、呼び出し元、既存の似た機能、テストを確認する。
2. 完了条件を、利用者から見える振る舞いとして書き直す。確かめ方のない条件は、確かめられる形にする。
3. ロジックより先に、扱う概念と状態の形を決める（`model-the-domain.md`、型のある言語では `type-system-discipline.md`）。
4. 「この要件が最初からあったら」の設計を描き、現状との差を変更対象にする（`redesign-from-first-principles.md`）。
5. 先に消せるものと、作らないものを決める（`subtract-before-you-add.md`、`laziness-protocol.md`）。
6. 妥当な設計が複数あり、結果が大きく変わる場合は、推奨案を添えてユーザーの判断に回す。読めば決まることは質問しない。
7. 作業を、単独で検証できる単位に分ける。依存される側を先にし、各単位に検証方法を付ける。

## 実装（Step 3）
1. 不要なものの削除、土台、振る舞いの順に進める。1単位ごとに検証してから次へ進む。
2. 外部からの入力は境界で変換する（`boundary-discipline.md`）。副作用や認証情報を扱う主体には、必要な権限だけを渡す（`least-privilege-and-separation.md`）。再実行されうる操作は収束させる（`make-operations-idempotent.md`）。
3. 既存の API を置き換える場合は、呼び出し元の移行と旧 API の削除まで行う（`migrate-callers-then-delete-legacy-apis.md`）。

## 検証（Step 3）
- 新しい振る舞い、失敗時の振る舞い、変えていない既存の振る舞いをテストする（`test-behavior-not-implementation.md`）。
- 利用者と同じ入口から実際に動かす（`prove-it-works.md`）。確認できない面は「未確認」と報告する。
- 差分を読み直し、要件に結び付かない行を消す。

## `/task` が所有すること
この Playbook は `task.md` の Phase 1 Step 1〜3 の内側だけで働く。承認ゲート、`approved-scope.txt`、ブランチ作成、Step 3.0 の逸脱停止、`/git-commit`、Phase 2 以降（`/docs-sync`・`/git-pr`・`/review-merge`）は `task.md` に従い、ここでは変えない。
