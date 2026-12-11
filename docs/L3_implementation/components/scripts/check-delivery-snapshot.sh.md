# `components/scripts/check-delivery-snapshot.sh`

## 目的・役割

plan 承認後から Phase 2 以降のリモート書き込みまでの間に、GitHub の対象 repository や push 先が変わっていないことを機械的に確認する（issue #517）。承認時点の配送先を `verify-session-approved.sh` が固定したスナップショットと、書き込み直前の現在値を比較し、不一致なら再承認を求めず停止して報告させる。

根拠: `components/scripts/check-delivery-snapshot.sh:1-16`

## 動作の概要

- `--emit`: 現在値を `key=value` 行で出力する。キーは `host` `repo` `base_branch` `remote` `fetch_urls` `push_urls` `remote_pushurl_set` `remote_mirror` `remote_pushdefault` `push_default` `push_followtags` `push_recursesubmodules` `url_rewrite_count` `tags_count` `tags_sha256` `submodules`。`gh repo view` で解決できない項目は `unresolved`。
- 引数なし（check）: `session-paths.sh delivery-snapshot` のスナップショットを読み、`scope_sha256` が現在の承認範囲ブロックの sha256 と一致することを確認し、`unresolved` を含まないことを確認したうえで、各キーを現在値と比較する。作業ブランチが空または base branch と同じ場合は `working_branch` を不一致とする。

出力と終了コード: `OK`（0）、`STOP: delivery target changed: <キー名,...>`（3。値は出さない）、`STOP: no delivery snapshot ...`（3。なし・scope 不一致）、`STOP: delivery target unresolved ...`（3）、使い方・環境エラー（2）。

根拠: `components/scripts/check-delivery-snapshot.sh:48-147`

## 重要な設計判断

- 保存・表示しない値: http(s) URL のユーザー情報、タグ名（件数と sorted 一覧の sha256 のみ）、設定元パス。`work.md` G-2 の転記禁止ルールを維持するため。
- 取得は verifier、比較は別スクリプトに分離した。同じ `--emit` 実装を共有するため取得と比較の項目がずれない。
- スナップショットのパスはマーカーの接頭辞を共有するので、hook の既存マーカー保護で AI の直接 Write を block できる。hook 変更は不要。
- 不一致時に再承認を求めないのは、承認基準が plan 本文から「承認時点の環境を固定したスナップショット」に変わったため（ユーザー決定、issue #517）。

## 統合ポイント

- 呼び出し元: `verify-session-approved.sh`（`--emit`）、`components/commands/git-pr.md`（push・PR 作成の直前、`/task` 経由のみ）、`components/commands/task.md` Phase 3（修正 push の直前）
- 参照先: `components/hooks/lib/session-paths.sh`、`git`、`gh repo view`（read-only）
- テスト: `tests/scripts/test-check-delivery-snapshot.sh`

## 注意事項・既知の制限

URL は取得した文字列を比較し正規化しない（`ssh://` と scp 形式の差は不一致になる）。`gh` が使えない環境ではスナップショットが `unresolved` となり、後続の比較が停止する。

## 変更履歴（git log より自動生成）

- bb13873 feat(#517): fix a delivery-target snapshot in the verifier and compare it before remote writes
