# `components/scripts/verify-session-approved.sh`

## 目的・役割

AI が Write で書いた session-approved が、ユーザーが plan とともに承認した Phase 1 の承認範囲ブロックと一致することを検証し、通過時に後続フェーズの固定 entry を追記して検証マーカーを書く（issue #516）。後続フェーズの権限を AI が自由に拡張することを防ぎ、hook が検証済みの session-approved だけを参照できるようにする。

根拠: `components/scripts/verify-session-approved.sh:1-14`

## 動作の概要

`verify-session-approved.sh <issue番号>` を repository 内で実行する。`session-paths.sh` から session-approved・マーカー・承認範囲ブロック（`approved-scope.txt`）・session tmp のパスを解決し（スクリプト自身の symlink を解決して toolkit 側の `hooks/lib/session-paths.sh` を使うため、Claude/Codex どちらのインストールでも同じ）、次を行う。

1. 承認範囲ブロック自体を検証する。不正なら plan 変更が必要なため STOP（exit 3）。
2. 試行回数（`session-approved.attempts`、承認範囲ブロックの sha256 に束縛）を確認する。3 回 NG 済みなら STOP。plan が変わる（承認範囲ブロックが変わる）とカウンタは自然にリセットされる。
3. session-approved の各行を検証し、承認範囲ブロックとの差（余剰・欠落）を調べる。問題があれば `NG: attempt n/3: ...`（exit 1）。3 回目の NG は STOP。
4. 通過時に固定テンプレートを追記する: `tool:git_write`、`tool:gh_issue_write:<N>`、`tool:gh_pr_write:<N>`、`gh api .../issues/<N>/parent` で read-only に辿った親 chain の `tool:gh_issue_write:<親番号>`、ログ追記先 2 ファイル。既存行は重複追記しない。
5. 配送先スナップショット（issue #517）を `check-delivery-snapshot.sh --emit` の出力として `session-approved.verified.delivery-snapshot`（mode 0600、先頭行に承認範囲ブロックの `scope_sha256`）へ read-only で固定し、キー名だけの要約を stderr に出す。gh が解決できない項目は `unresolved` として保存し、verifier 自体は失敗させない（後続の比較が停止する）。マーカーはスナップショットの後に書くため、有効なマーカーはスナップショットの存在を意味する。
6. マーカー `session-approved.verified`（mode 0600、`scope_sha256` と最終 session-approved の `approved_sha256`）を原子的に書く。検証済みで内容が変わっていなければ再実行は `OK: already verified` で何もしない。

終了コード: 0 OK、1 NG（再試行可）、2 使い方・環境エラー（stderr）、3 STOP。

根拠: `components/scripts/verify-session-approved.sh:28-202`

## 検証ルール

入力に許されるのは `file:<絶対パス>` と `tool:git_write` / `tool:gh_label_write` のみ。次を拒否する: 未知カテゴリ、番号付き `tool:gh_*`（テンプレート専用）、不正形式、相対パス、glob・展開文字、`.`/`..`/`//` を含む非正規パス、`.git` 配下、session control ファイル（session-approved・マーカー・attempts）、repository 外（許可: repository 配下・session tmp 配下・ログ 2 ファイル）。パスは `realpath -m` で解決してから判定するため、symlink 経由の脱出も拒否される。

根拠: `components/scripts/verify-session-approved.sh:94-133`

## 重要な設計判断

- マーカーは秘密鍵を持たないハッシュ束縛であり、悪意ある AI の偽造を暗号的には防げない。そのため hook がマーカーパスへの Write・rm を自動承認しない追加ガードを持つ。鍵も同じ state dir に置くことになり到達可能性が変わらないため HMAC は採用していない。
- 承認範囲ブロックがユーザーが見た plan と同一であることは script では証明できない。plan 表示との一致は AI の責務として残る。
- 承認範囲ブロックの不正は NG ではなく STOP とする。plan の変更・再承認が必要な事象であり、AI の書き直しで解決してはならないため。

## 統合ポイント

- 呼び出し元: `components/commands/task.md` Step 2（承認後）
- 参照先: `components/hooks/lib/session-paths.sh`、`components/scripts/check-delivery-snapshot.sh`（スナップショット取得）、`gh api`（親 chain、read-only）
- マーカーの消費側: `components/hooks/auto-approve-readonly.sh`（`session_approved_is_verified`）
- インストール: `install.sh` の `install_project_scripts`（`.claude/scripts/`・`.codex/scripts/`）
- クリーンアップ: `components/hooks/cleanup-session.sh` が `sessions/<sid>/` を再帰削除するためマーカー・attempts も消える
- テスト: `tests/scripts/test-verify-session-approved.sh`、`tests/scripts/test-check-delivery-snapshot.sh`、`tests/hooks/test-approval-hooks.sh`

## 注意事項・既知の制限

親 chain の解決に失敗した場合（gh 不可・親なし）は親 entry なしで通過する。その場合の親 close は確認プロンプトになる。

## 変更履歴（git log より自動生成）

- bb13873 feat(#517): fix a delivery-target snapshot in the verifier and compare it before remote writes
- 9c41f93 feat(#516): add session-approved verifier with verification marker and hook check (#522)
