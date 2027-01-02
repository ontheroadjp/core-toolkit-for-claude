# /task-manager（親 issue の経路）

open な sub-issue を持つ親 issue を、子ごとに実装し、1つの PR で配送する内部手順です。「子」は、open な sub-issue のうち `pending` ラベルのないものだけを指します。`/work`・`/work-multi` からだけ到達します。直接起動する入口ではなく、スキルもありません。

このファイルは、親 issue に固有の手順だけを持ちます。`commands/task-manager.md` を完全に Read し、ここで読み替えを指定しない部分はすべてそれに従います。

```text
受付（作業対象の確認）→ 子ごとに（プラン承認 → 実装 → 親ブランチへ1コミットで取り込み）→ PR・レビュー・CI・merge を1回 → close の確認
```

以下、`#<P>` は親 issue、`#<C>` は子の issue を指す。

## 受付（`/work` Phase 0 の続き）

書き込みの前に、読み取りだけで行う。1つでも停止条件に当たれば、理由と「全体の状況」（手順4）を報告して全体を終了する。この場合、承認は求めない。

1. `#<P>` の open な native sub-issue ごとに、`commands/work.md` P-2 と同じ項目を取得する。closed の sub-issue は件数だけを数える。
   - `pending` ラベル（完全一致）のある open な sub-issue は「対象外」とし、実装も、手順2の判定もしない。`pending` は実装するか未定の提案を表すためである。
2. 次の場合は停止する。
   - 子が1件もない（open な sub-issue がすべて対象外）
   - 子に `agenda` ラベルがある（`/mtg #<C>` を案内する）
   - 子が open な sub-issue を持つ
   - 子に open な blocker があり、それが今回の子に含まれない（blocker が対象外の sub-issue なら、`pending` であることも報告する）
   - 子の `blockedBy` が循環している
   - `#<P>` または子の番号について、競合する branch・worktree・open PR がある（P-2 と同じ規則。`parent/<P>-` で始まるブランチも含む）
3. 子の順番を決める。blocker を先にし、制約がなければ GitHub の sub-issue の順とする。件数の上限はない。
4. 「全体の状況」をユーザーに示す。sub-issue の総数と、closed・open・作業対象（子）・対象外の件数、作業対象の番号とタイトル（実装順）、対象外の番号・タイトル・理由を含める。

   ```text
   #746 の sub-issue: 全7件（closed 5 / open 2 → 作業対象 1・対象外 1）
   作業対象（実装順）: 1. #763 Slim playbook/principle contract tests …
   対象外: #751 Require read-only GitHub token … （pending）
   ```

5. 対象外が1件でもあれば、この作業対象で進めてよいかを1つの質問で尋ね、`commands/work.md` の「Slack 通知に渡す状態」に従って返答を待つ。承認されるまで Phase 1 へ進まない。
   - 断られたら、何も変更せずに全体を終了する。
   - 作業対象を変えたい場合は、`pending` ラベルを付け外しして再実行するよう案内し、終了する。
   - この承認は作業対象の選定だけを決める。子ごとのプラン承認は省略しない。
6. 対象外がなければ質問せずに、あれば承認を得てから、`commands/work.md` の Phase 1 へ進む。closed の sub-issue は、質問する理由にしない。子が1件だけでも、この経路を使う。

## 親ブランチ

- 名前は `parent/<P>-<slug>` とする。`merge-pr.sh` は `parent/<番号>-` で始まる名前だけを rebase merge するため、この形を変えない。
- 最初の子のプランが承認された後、worker を再開する前に、最初の子の `Base SHA`（latest `origin/main`）から作り、その先端へ detach する。

  ```bash
  git branch --no-track "parent/<P>-<slug>" <Base SHA>
  git switch --detach "parent/<P>-<slug>"
  ```

- 子の計画中は、いつも親ブランチの先端に detach しておく。ブランチ上で保存したログは、そのブランチの作業の記録になり、次の子の worker に引き継げないためである。

## 子の実装

順番どおりに1件ずつ、`commands/task-manager.md` の Phase 1・2 と「plan 承認後」に従う。プランの承認は子ごとに行い、worker も子ごとに新しく `start` する。次だけを読み替える。

- **起点**: Phase 1 手順1の `origin/main` への更新は、最初の子だけで行う。2件目以降の `Base SHA` は親ブランチの先端とする。手順1の blocker の再確認では、取り込み済みの子を解決済みとみなす。
- **payload**: `Base SHA` と `Input position`（`<何件目>/<子の件数>`）を今回の値にし、次を加える。

  ```text
  Parent delivery: this issue is a sub-issue of #<P>. Its commits are taken into parent/<P>-<slug> and delivered by one PR for #<P>.
  Base SHA above is the tip of the parent branch, not origin/main. Create feat/<C>-<slug> from it.
  Wherever task.md Phase 2 or docs-sync.md compares with `main`, use Base SHA instead, so that earlier sub-issues are not counted as your changes.
  ```

- **プランの質問**: 承認後に進む範囲を「親ブランチへの取り込みまで」とする。最後の子では「取り込みの後、全体の PR の merge まで」とする。
- **実装履歴**: 親の経路では記録しない（`begin`・`finish` を実行しない）。1つの merge が複数の issue を含み、比較の対象にならないためである。
- **handoff の後**: 「container handoff 後」の手順1の照合と、子のブランチでの `pending-log.sh check <承認済み repository> "#<C>"` だけを行い、push と PR 作成の代わりに「取り込み」へ進む。`check` が 0 以外なら取り込まず、同手順2の扱いに従う。取り込んだ後では、子の worker に直させられないためである。子の PR タイトル・本文は「配送」で使うため保持する。
- **ログ**: `absorb` が前の子の記録を `held … claimed by the branch feat/<C>-…` と出力するのは正常である。記録は前の子のコミットに入っている。

## 取り込み

子のブランチを、親ブランチにちょうど1コミットで取り込む。次のブロックを `${SESSION_TMP_DIR}/take-sub-issue.sh` に Write し、対象の作業ディレクトリで実行する。

```bash
cd "<対象の作業ディレクトリ>" && bash "<SESSION_TMP_DIR>/take-sub-issue.sh" "parent/<P>-<slug>" "feat/<C>-<slug>" "<子の PR タイトル>"
```

```bash take-sub-issue
set -euo pipefail
parent=$1 child=$2 title=$3
git switch --quiet "$parent"
# Each step is skipped when it is already done, so a rerun continues an interrupted one.
git diff --cached --quiet "$child" || git merge --quiet --squash "$child"
git diff --quiet "$child" # before the commit: the result must be exactly the content of the child
git diff --cached --quiet HEAD || git commit --quiet -m "$title"
[ "$(git log -1 --format=%s)" = "$title" ]
git switch --quiet --detach "$parent"
```

- 成功したら次の子へ進む。最後の子なら「配送」へ進む。
- 0 以外で終了したら、親ブランチを直さずに停止し、「失敗したとき」に従う。中断しただけなら、同じコマンドを再実行する。
- 子のブランチは削除しない。

## 失敗したとき

子が `failed` になった場合や、取り込みに失敗した場合は、push も PR 作成もせず、次の子も始めない。取り込み済みの子は親ブランチに残る。次を報告し、ユーザーに選んでもらう。

- 取り込み済みの子、失敗した子と理由、未着手の子、親ブランチと子のブランチの名前
- 選択肢:
  1. 同じ worker を再開して続ける（`commands/task-manager.md` の「失敗と中断」）
  2. 取り込み済みの子だけを配送する（1件以上ある場合）
  3. ここで終える

失敗した子の未コミットの変更は捨てない。2 を選んだときに残っていれば、同じ worker に子のブランチへ commit させてから配送へ進む。できなければ停止して報告する。

## 配送（1回だけ）

1. `git switch "parent/<P>-<slug>"` を実行し、作業ツリーが clean で、`origin/main` にないコミットが取り込んだ子の数と同じことを確認する。
2. `${SESSION_TMP_DIR}/pr-title.txt` に `<type>(#<P>): <英語の説明>` を書く。`pr-body.md` は、子の handoff の `pr_body` を `templates/pr.md` の形にまとめて書く。
   - 取り込んだ子ごとに `Closes #<C>` を1行ずつ書く。`#<P>` には close キーワードを付けない。付けると、完了条件の確認より先に GitHub が close するためである。
   - 逸脱・未達、Playbook と原則、`Plan Second Opinion`、変更ファイル、検証結果、別作業のログの明記、docs sync の結果は、どの子のものも落とさない。子によって違う内容には子の番号を付ける。
   - 集計される節の固定形式は変えない。同じ Playbook・原則は1行にまとめ、子の番号は理由の中に書く。
   - 対象外の sub-issue と、配送しない子があれば、その番号と理由を書く。
3. 「container handoff 後」の手順2（`/git-pr` の実行）と手順3を行う。head の照合には親ブランチの先端を使い、`link` には `#<P> / PR #<PR>` を渡す。`/git-pr` の `pending-log.sh check` には `#<P>` と取り込んだ子すべての番号を渡し、0 以外なら worker を再開せずに停止して報告する。
4. `commands/task-manager.md` の Phase 3 を行う。`commands/review-merge.md` には、`issue: #<P>`、取り込んだ子すべての承認済みプラン（完了条件・範囲・方法・ユーザー決定事項を、子の番号つきで）、次の `reviewer_agent` を渡す。
   - `--agent` が明示されていれば、その agent
   - なければ、子の計画で使った agent のうち、どの子も実装していないもの。いなければ、最後の子に記録した `reviewer_agent`
5. レビューと CI の修正は、親ブランチの末尾に新しいコミットとして加える。履歴の書き換えと force push はしない。
   - `commands/task-manager.md` の「修正 worker」に従い、指摘が属する子の `worker_agent` で新しい会話を始める。特定できなければ最後の子のものとする。
   - payload は次を読み替える。`Issue` と `Approved plan` は指摘に関係する子のもの（特定できなければ取り込んだ子すべて。子の番号を付ける）、`Work` は `#<P> / PR #<PR>`、`Branch` は `parent/<P>-<slug>`、`Base SHA` は最初の子のもの（PR 全体の差分を見るため）とする。
   - 修正は1回につき1コミットとし、ログは別のコミットにする（`commands/task.md` の「修正の手順」と同じ）。rebase merge でそのまま `main` に残るためである。
6. merge は `merge-pr.sh` が rebase merge で行い、子ごとのコミットと修正のコミットが `main` に一直線に残る。rebase merge が拒否された場合は `stopped` とし、squash merge で代替しない。

## close の確認

子は PR 本文の `Closes` によって GitHub が close し、`#<P>` は `commands/review-merge.md` が呼ぶ `/close-issue #<P>` が、完了条件を満たす場合だけ close する。

GitHub の close が遅れ、`/close-issue #<P>` が取り込んだ子を open として止まった場合は、取り込んだ子のうち open のものごとに、親 chain（`#<P>` とその祖先）を渡して `commands/close-issue.md` を実行する。最後の子で `#<P>` の確認も行われる。

対象外の sub-issue と、配送していない子は close しない。それらが open の間は `/close-issue` が `#<P>` を open のまま残す。これは正常な結果であり、失敗として扱わない。

## `/work` への報告

`commands/task-manager.md` の Phase 4 の形式で返す。`issue_states` には `#<P>` とすべての子を含め、対象外の sub-issue も「`pending` のため対象外」として書く。

残した子のブランチは、`manual_recovery` に一覧と、ユーザーが実行できる削除コマンドを書く。squash で取り込んだブランチを Git は未 merge とみなすため、`-d` では削除できない。AI はこのコマンドを実行しない。

```bash
git branch -D feat/<C1>-<slug> feat/<C2>-<slug>
```

merge されていない子のブランチは、削除コマンドに含めず、未 merge であることを書く。
