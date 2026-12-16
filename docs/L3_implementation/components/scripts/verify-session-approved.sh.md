# `components/scripts/verify-session-approved.sh`

## 目的・役割

AI が Write で書いた session-approved が、ユーザーが plan とともに承認した Phase 1 の承認範囲ブロックと一致することを検証し、通過時に検証マーカーを書く（issue #516）。承認後の範囲拡張を AI が自由に行うことを防ぎ、hook が検証済みの session-approved だけを参照できるようにする。session-approved とマーカーは Phase 1 Step 3 のガードだけを表し、Phase 2 以降の entry は一切追加しない（issue #550）。

根拠: `components/scripts/verify-session-approved.sh:1-14`

## 動作の概要

`verify-session-approved.sh [verify|<issue番号>|release|amend]` を repository 内で実行する（引数なしと `verify` は検証。番号は互換のため受け付けて無視する）。`session-paths.sh` から session-approved・マーカー・承認範囲ブロック（`approved-scope.txt`）・session tmp のパスを解決し（スクリプト自身の symlink を解決して toolkit 側の `hooks/lib/session-paths.sh` を使うため、Claude/Codex どちらのインストールでも同じ）、次を行う。

1. 承認範囲ブロック自体を検証する。不正なら plan 変更が必要なため STOP（exit 3）。
2. 試行回数（`session-approved.attempts`、承認範囲ブロックの sha256 に束縛）を確認する。3 回 NG 済みなら STOP。plan が変わる（承認範囲ブロックが変わる）とカウンタは自然にリセットされる。
3. session-approved の各行を検証し、承認範囲ブロックとの差（余剰・欠落）を調べる。問題があれば `NG: attempt n/3: ...`（exit 1）。3 回目の NG は STOP。
4. 通過時に固定 entry `tool:git_write` だけを（承認範囲ブロックにない場合のみ）追記する。Phase 2 以降用の `tool:gh_issue_write:<N>`・`tool:gh_pr_write:<N>`・親 chain・ログ追記先は追加しない。
5. 配送先スナップショット（issue #517）を `check-delivery-snapshot.sh --emit` の出力として `session-approved.verified.delivery-snapshot`（mode 0600、先頭行に承認範囲ブロックの `scope_sha256`）へ read-only で固定し、キー名だけの要約を stderr に出す。gh が解決できない項目は `unresolved` として保存し、verifier 自体は失敗させない（後続の比較が停止する）。マーカーはスナップショットの後に書くため、有効なマーカーはスナップショットの存在を意味する。
6. マーカー `session-approved.verified`（mode 0600、`scope_sha256` と最終 session-approved の `approved_sha256`）を原子的に書く。検証済みで内容が変わっていなければ再実行は `OK: already verified` で何もしない。

サブコマンド:

- `release`: Phase 2 開始時にマーカーだけを削除し、承認範囲ブロックの sha を持つ `session-approved.released` を書く。session-approved と配送先スナップショットは残す（`check-delivery-snapshot.sh` はマーカーに依存しない）。マーカーがなければ何もしない。`release` 後の通常 `verify` は STOP（範囲を広げて再検証する抜け道を塞ぐ）。
- `amend`: ユーザーが再承認した新しい承認範囲ブロックを検証し（不正なら STOP で既存のガードを変更しない）、マーカーと `.released`・attempts を削除し、承認範囲ブロックから session-approved を作り直して通常の検証・スナップショット再取得・マーカー書き込みを行う。旧・新の `scope_sha256` を `session-approved.amend-log` に 1 行追記する。`amend` は hook の自動承認対象ではなく、通常の権限確認に従う。

終了コード: 0 OK、1 NG（再試行可）、2 使い方・環境エラー（stderr）、3 STOP。

根拠: `components/scripts/verify-session-approved.sh:1-230`

## 検証ルール

入力に許されるのは `file:<絶対パス>` と `tool:git_write` / `tool:gh_label_write` のみ。次を拒否する: 未知カテゴリ、番号付き `tool:gh_*`（Phase 2 以降はこのガードの対象外）、不正形式、相対パス、glob・展開に使われる文字（`*`、`?`、`{`、`$`、`~`）、`.`/`..`/`//` を含む非正規パス、`.git` 配下、session control ファイル（session-approved・マーカー・attempts・released・amend-log）、repository 外（許可: repository 配下・session tmp 配下）。角括弧はパスの一部として扱い、承認範囲との照合でパターン展開しない。パスは `realpath -m` で解決してから判定するため、symlink 経由の脱出も拒否される。

根拠: `components/scripts/verify-session-approved.sh:116-153`, `components/scripts/verify-session-approved.sh:201-224`

## 重要な設計判断

- マーカーは秘密鍵を持たないハッシュ束縛であり、悪意ある AI の偽造を暗号的には防げない。そのため hook がマーカーパスへの Write・rm を自動承認しない追加ガードを持つ。鍵も同じ state dir に置くことになり到達可能性が変わらないため HMAC は採用していない。
- 承認範囲ブロックがユーザーが見た plan と同一であることは script では証明できない。plan 表示との一致は AI の責務として残る。
- 承認範囲ブロックの不正は NG ではなく STOP とする。plan の変更・再承認が必要な事象であり、AI の書き直しで解決してはならないため。

## 統合ポイント

- 呼び出し元: `components/commands/task.md`（Step 2 の検証、Phase 2 Step 0 の `release`、Step 3.0 の `amend`）、`components/commands/patch.md`（検証・Phase 3 の `release`・`amend`）
- 参照先: `components/hooks/lib/session-paths.sh`、`components/scripts/check-delivery-snapshot.sh`（スナップショット取得）
- マーカーの消費側: `components/hooks/auto-approve-readonly.sh`（`session_approved_is_verified`）
- インストール: `install.sh` の `install_project_scripts`（`.claude/scripts/`・`.codex/scripts/`）
- クリーンアップ: `components/hooks/cleanup-session.sh` が `sessions/<sid>/` を再帰削除するためマーカー・attempts も消える
- テスト: `tests/scripts/test-verify-session-approved.sh`、`tests/scripts/test-check-delivery-snapshot.sh`、`tests/hooks/test-approval-hooks.sh`

## 注意事項・既知の制限

- `amend` の「ユーザー承認後にだけ実行する」は運用上の約束であり、script では証明できない。hook の許可リストに入れないことで、通常の権限確認を承認の確認点にする（auto mode の分類器が自動で通す可能性は残る）。
- 親 chain の解決・close の承認範囲は呼び出し元（`/task` Phase 3、`/review-merge`）の責務で、この script は扱わない。

## 変更履歴（git log より自動生成）

- b7ba81a feat(#550): limit the session-approved marker to the Phase 1 guard with release and amend
- 0f71da3 docs(#517): narrow deviation rule and Step 2 plan scope to Phase 1 (#523)
- 9c41f93 feat(#516): add session-approved verifier with verification marker and hook check (#522)
