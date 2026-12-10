# /close-issue

issue を close し、native sub-issue の親 issue の sub-issue が全て closed になった場合は親も close する standalone command です。`/work` のルーティングには組み込まない。`commands/review-merge.md` と `commands/task.md` Phase 3 の squash merge 後に呼ばれる。

```text
/close-issue #123
/close-issue 123
```

## 原則

- close するかどうかは GitHub API の sub-issue 状態だけで決める。LLM の判断・推測は入れない。
- 明示的な `/close-issue` 呼び出し（呼び出し元 command からの呼び出しを含む）自体が close の承認である。親 issue を close する前にユーザー確認を挟まない。
- 親 issue の close は、呼び出し元の作業プランで事前承認される。`/task`・`/review-merge` は plan 作成時に対象 issue の親 chain（親・祖先 issue の番号）を GitHub API（read のみ）で解決して plan に明記し、`tool:gh_issue_write:<親番号>` を session-approved に含める（`tool:gh_issue_write:<N>` は対象番号 N のみを承認する既存の hook 仕様で足りる。hook は変更せず、承認範囲は plan に明記した番号に限る）。plan 承認が親の close の承認を兼ねるため、close 時に確認プロンプトは出ない。
- 判定は読み取りのみの `gh api`（`gh api` の GET）で行う。close 以外の書き込みはしない。

## 決定表

判定は下記の判定スクリプトが出力する行に従う（reference implementation。テスト `tests/commands/test-close-issue.sh` はこのブロックを抽出して実行する）。

| 状況 | 動作 |
|---|---|
| 対象が親で open な sub-issue がある | 何も close せず停止（exit 2）。open な sub-issue を列挙する |
| 対象が親で sub-issue が全て closed | 対象が open なら close する。さらに上位の親も確認する |
| 対象が子で兄弟が全て closed | 対象が open なら close し、親を close する。親の親にも同じ確認を繰り返す |
| 対象が子で兄弟に open がある | 親は close しない（`HOLD`）。open な兄弟を報告する。対象自身が open の場合のみ対象を close する |
| 親子なし | open なら close。既に closed なら `ALREADY_CLOSED` を報告して何もしない |

「not planned」で closed の sub-issue / 兄弟は closed として数え、`NOTE` 行で close reason を報告する。

## 判定スクリプト

引数は issue 番号 1 つ。出力行は `CLOSE <N>`、`ALREADY_CLOSED <N>`、`HOLD <parent> OPEN <n,...>`、`STOP <N> OPEN_SUB_ISSUES <n,...>`、`NOTE <n> <state_reason>`。

```bash close-issue-plan
set -euo pipefail
issue=$1
api() { gh api "repos/:owner/:repo/issues/$1$2"; }
open_list() { jq -r '[.[] | select(.state == "open") | .number] | join(",")'; }
notes() { jq -r '.[] | select(.state == "closed" and .state_reason == "not_planned") | "NOTE \(.number) not_planned"'; }

target_state=$(api "$issue" "" | jq -r .state)
subs=$(api "$issue" "/sub_issues")
open_subs=$(printf '%s' "$subs" | open_list)
if [ -n "$open_subs" ]; then
  printf 'STOP %s OPEN_SUB_ISSUES %s\n' "$issue" "$open_subs"
  exit 2
fi
printf '%s' "$subs" | notes

if [ "$target_state" = "open" ]; then
  printf 'CLOSE %s\n' "$issue"
else
  printf 'ALREADY_CLOSED %s\n' "$issue"
fi

cur=$issue
while parent=$(api "$cur" "/parent" 2>/dev/null | jq -r .number); do
  siblings=$(api "$parent" "/sub_issues")
  open_sib=$(printf '%s' "$siblings" | jq -r --argjson cur "$cur" '[.[] | select(.state == "open" and .number != $cur) | .number] | join(",")')
  printf '%s' "$siblings" | notes
  if [ -n "$open_sib" ]; then
    printf 'HOLD %s OPEN %s\n' "$parent" "$open_sib"
    break
  fi
  if [ "$(api "$parent" "" | jq -r .state)" = "open" ]; then
    printf 'CLOSE %s\n' "$parent"
  else
    printf 'ALREADY_CLOSED %s\n' "$parent"
  fi
  cur=$parent
done
```

親が存在しない場合、`/parent` は 404 を返し、ループは終了する。

## 手順

1. 引数（`#N` または `N`）を検証する。issue 番号でなければ停止する。
2. 判定スクリプトを引数 N で実行する。`gh` が失敗した場合（認証・ネットワークなど）は、再試行せず失敗内容を報告して終了する。
3. `STOP` が出た場合は何も close せず、open な sub-issue を列挙して報告し、終了する。
4. `CLOSE <n>` 行を出力順（対象 → 親 → 親の親）に実行する: `gh issue close <n> --repo <owner>/<repo>`。close できなかった場合（権限不足など）は、以降の `CLOSE` 行も実行せず中断し、手順 5 の報告に「未 close」として記録する。子 issue が close されないと親の条件が崩れるため、後続は実行しない。
5. 報告する。
   - close した issue（親を含む。各番号と、何の sub-issue が全て closed だったか）
   - 変更しなかった理由（`HOLD` の open な兄弟、`ALREADY_CLOSED`）
   - `NOTE` の close reason（not planned で closed の sub-issue）
   - 未 close の issue 番号と理由（あれば）

## 呼び出し元との関係

- 呼び出し元の merge 結果は変更しない。close-issue の失敗・未 close は merge の成否に影響せず、報告に含めるだけにする（停止条件ではない）。
- 呼び出し元は merge 済み PR が解決する issue 番号を渡す。issue がない PR では呼ばない。

## 親 chain の事前承認（呼び出し元の plan 節）

- 呼び出し元（`/task`・`/review-merge`）は plan 作成時に、`gh api repos/:owner/:repo/issues/<N>/parent` を対象 issue から親がなくなるまで辿って親・祖先 issue の番号を解決し（read のみ）、plan に「親 chain: #P1, #P2」と明記する。親がなければ「親 chain: none」と書く。
- 解決した各番号を `tool:gh_issue_write:<番号>` として plan の利用ツールと session-approved に含める。plan に書かれていない番号は承認されない。
- plan 作成後に親 chain が変わり、`CLOSE` 行が承認済み番号の外を指す場合は、その close を実行せず番号を報告する。
