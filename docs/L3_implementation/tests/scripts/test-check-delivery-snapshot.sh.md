# `tests/scripts/test-check-delivery-snapshot.sh`

## 目的・役割

`components/scripts/check-delivery-snapshot.sh` と、`verify-session-approved.sh` によるスナップショット固定の契約を検証する（issue #517）。

## 動作の概要

一時 git リポジトリ（資格情報付きの remote URL）と偽 `gh` を使い、次を確認する。スナップショット未作成の停止、verifier による取得（mode 0600、承認範囲ブロックの hash 束縛、資格情報・ローカルパスを含まないこと）、一致時の `OK`、URL・pushurl・`push.followTags`・mirror・タグ・サブモジュール・repo・base・作業ブランチの変更でキー名のみを出して exit 3、scope 変更・未解決・使い方エラー、hook によるスナップショットへの Write block。

根拠: `tests/scripts/test-check-delivery-snapshot.sh:1-end`

## 統合ポイント

`components/scripts/check-delivery-snapshot.sh`、`components/scripts/verify-session-approved.sh`、`components/hooks/lib/session-paths.sh`、`components/hooks/auto-approve-readonly.sh`

## 変更履歴（git log より自動生成）

- bb13873 feat(#517): fix a delivery-target snapshot in the verifier and compare it before remote writes
