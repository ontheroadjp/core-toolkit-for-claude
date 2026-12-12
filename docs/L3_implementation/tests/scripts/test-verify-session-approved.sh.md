# `tests/scripts/test-verify-session-approved.sh`

## 目的・役割

`components/scripts/verify-session-approved.sh` の契約（issue #516）と、session 状態が repository ごとに分離されること（issue #515、並行ケースは #524）を検証する。CI の `approval-hooks` job でも実行される。

## 動作の概要

一時 git repository と偽 `gh`（`FAKE_BIN`。呼び出しを記録して常に失敗する）を使い、`CLAUDE_CODE_KIT_STATE_HOME` と `CLAUDE_CODE_KIT_TMP_ROOT` を一時ディレクトリへ向けて次を確認する。実 `gh` 認証・ネットワーク・checkout 外のファイルには依存しない。

- 承認範囲と session-approved が一致する場合の OK、Phase 2 以降の entry を追記しないこと（親 chain を解決しない）、検証マーカー（mode 0600、approved-scope と session-approved の hash 束縛）、配送先スナップショットの作成
- 再実行の冪等性、検証後の session-approved 改ざんの再検査、issue 番号なしの検証、承認範囲ブロックに `tool:git_write` がない場合の追記（issue #550）
- `release`: マーカー削除・スナップショット維持・`.released` 記録・冪等性、`release` 後の通常 verify が STOP、マーカーなしの `release` が no-op
- `amend`: 再承認した範囲の検証と session-approved の再生成、マーカー・スナップショットの新 hash への束縛、監査行（旧・新 hash）、`release` 後の `amend`、不正な承認範囲ブロックでは STOP して既存のマーカーを変えないこと
- extra / missing / 未知カテゴリ / 非正規パスなどの NG（exit 1）と STOP（exit 3）、マーカーを書かないこと
- インストール先 symlink 経由の実行
- hook がマーカーの有効時だけ session-approved を参照し、改ざん時は確認プロンプトへ戻ること（end-to-end）

### 並行2リポジトリケース（#524）

同一 session id・同一 state/tmp root で、別 basename の2つの scratch repository を同時に処理する。barrier ファイルが作られるまで両 worker がスピンし、作成後に session-approved と approved-scope の書き込み、verifier、hook 判定を同時に実行する。1回の実行で5ラウンドを fresh session id で繰り返す。各 repository について次を確認する。

- session-approved が自分の entry だけと厳密一致する（相手の repository パスが混ざらない）
- approved-scope が自分の内容である
- マーカーの `approved_sha256` と `scope_sha256` が自分のファイルと一致する
- session / tmp ディレクトリに相手の repository パスが現れない
- verifier が成功し、hook が自分のマーカーで approve する
- 同一 session id でも session-approved のパスが repository ごとに異なる

negative control として、両 repository に同じ `CLAUDE_CODE_KIT_SESSION_DIR` を与えて分離を外した場合に、同じ検査が違反を検出することを assert する。検査が常に通るだけのテストにならないための確認である。

根拠: `tests/scripts/test-verify-session-approved.sh:1-end`

## 重要な設計判断

- 並行性は barrier による同時起動で担保し、sleep に頼らない。ラウンド数は実行時間（数秒）と検出力のバランスで5にしている。
- 期待値は session-approved の完全一致で判定する。部分一致では混入を見逃すため。

## 統合ポイント

`components/scripts/verify-session-approved.sh`、`components/hooks/lib/session-paths.sh`、`components/hooks/auto-approve-readonly.sh`、`.github/workflows/test.yml`（`approval-hooks` job の step）

## 注意事項

`jq` と git が必要。`gh` は偽物に差し替えるため認証不要。

## 変更履歴（git log より自動生成）

- b7ba81a feat(#550): limit the session-approved marker to the Phase 1 guard with release and amend
- 2173254 feat(#524): run session-state and workflow suites in CI and add concurrent two-repository case (#525)
- 0f71da3 docs(#517): narrow deviation rule and Step 2 plan scope to Phase 1 (#523)
- 9c41f93 feat(#516): add session-approved verifier with verification marker and hook check (#522)
