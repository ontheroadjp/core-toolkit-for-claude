# /git-pr

## PR 文面

呼び出し元（`/task`・`/concept-maker`）から `SESSION_TMP_DIR` を引き継いでいる場合はそのまま再利用する。単独実行では `bash .toolkit/hooks/lib/session-paths.sh session-tmp-dir` で解決する。失敗時は停止する。

ここに英語の `pr-title.txt`（1行）と `pr-body.md` を用意する。内部引き継ぎファイルは公開 PR 本文に含めない。単独実行で不足する場合は `git log main...HEAD --oneline` と `git diff main...HEAD` から生成する。本文は `.toolkit/templates/pr.md` を使い、なければ最小限にする。

- docs sync 結果の追記は、既に含む handoff では不要。単独実行とホストでは同じ作業の `pr-docs-sync-result.md` があれば1回だけ末尾に含める。
- `/concept-maker` から呼ばれた場合: 常にスキップする。

## 配送

対象リポジトリのルートで次を実行する。値は個別に引用する。

```bash
python3 -IB .toolkit/scripts/deliver-pr.py <mode> --session "<SESSION_TMP_DIR>" --branch "<branch>" --sha "<head_sha>" --base-sha "<Base SHA>" --main-sha "<開始時のローカル main SHA>" --remote "<remote>" --repo "<owner/repo>" --base "<base>" --head "<branch または fork の owner:branch>" [--issue N] [--child C ...]
```

- 配送先は承認済みの値を使う。task・child は handoff の branch・head_sha、起動時の Base SHA と issue 番号を渡す。child は取り込み前の検査のみ。
- parent は親番号と取り込み順に繰り返す `--child`、最初の Base SHA と親ブランチの先端を使う。fix は同じ引数を修正後の handoff に合わせて更新し、既存 PR へ配送する。
- concept-maker と standalone は issue 指定なし。現在の branch・HEAD とローカル main を使う。単独実行の remote は origin、repo は `gh repo view`、base は main、head は現ブランチとする。

### `/work-host` から呼ばれた場合

固定した `<TOOLKIT>/scripts/deliver-pr.py` を work-host で実行する。渡された SESSION_TMP_DIR、issue 番号、開始時の main と作業ブランチの HEAD を使う。

## 結果

- outside scope は列挙された差分を確認する。承認範囲と固定工程に収まると判断できる場合だけ同じ入力に `--accept-scope <出力された値>` を追加して再実行する。
- pending-log check の失敗は終了コードと出力を呼び出し元へ返す。その他の異常は停止して報告する。中断後は同じ引数で再開できる。
- 成功時は PR URL と unlinked を呼び出し元へ返す。review・merge は呼び出し元が担う。
