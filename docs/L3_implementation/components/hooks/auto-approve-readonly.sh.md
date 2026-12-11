# `components/hooks/auto-approve-readonly.sh`

## 目的・動作

Claude Code の PreToolUse と Codex CLI の PermissionRequest に対し、操作の自動承認や通常の許可フローへの委譲を判定する。詳細な判定順序と安全境界は [hook specification](auto_approve_readonly.md) を参照する。

working repo 内の Write、Edit、apply_patch、対象の rm 操作では `do_wip_commit` を呼ぶ。現在の HEAD が名前付きの非 `main` branch で、未コミット変更がある場合だけ `git add -A` と WIP commit を試みる。`main`、detached HEAD、branch 名を取得できない場合はステージもコミットもしない。WIP 作成は best-effort であり、スキップまたは失敗しても承認判定は従来どおり続く。

根拠: `components/hooks/auto-approve-readonly.sh`（`do_wip_commit`、Write / Edit / apply_patch / rm dispatch）

## 統合と制限

Codex の `PermissionRequest` で自動承認せず通常の許可フローに渡す場合、同梱の `notify-slack.sh` があれば承認待ちを通知した上で中立応答 `{}` を返す。通知の成否による許可判定の変更はない。

`install.sh` がエージェントごとに hook を登録し、`tests/hooks/test-approval-hooks.sh` が判定と WIP 作成を検証する。`main` 等では削除操作が承認されても WIP による退避はない。

## repository 別 session state（issue #515）

payload の `.cwd`（`--explain` は `$PWD`）から `repo_key_resolve` で repo-key を解決し、session-approved は `sessions/<sid>/<repo-key>/`、session tmp は `<tmp root>/<sid>/<repo-key>/` を参照する。repository を解決できない場合は session-approved も session tmp も参照せず、通常の確認プロンプトへ fall back する（`SESSION_ID_IS_FALLBACK` と同じ扱い）。`CLAUDE_CODE_KIT_SESSION_APPROVED_FILE` は従来どおり最優先の override。

根拠: `components/hooks/auto-approve-readonly.sh:54-73`

## 検証マーカー（issue #516）

session-approved は、`session-approved.verified`（`scope_sha256` と `approved_sha256` の2行）が存在し symlink でなく、`approved_sha256` が現在の session-approved の sha256 と一致する間だけ参照される（`session_approved_is_verified`）。それ以外（マーカーなし・改ざん・検証後の session-approved 編集）では repository 未解決時と同じく `SESSION_ID_IS_FALLBACK=1` になり、通常の確認プロンプトへ fall back する。マーカーを書けるのは `components/scripts/verify-session-approved.sh` だけで、マーカーパスへの Write は block、Edit は確認プロンプト、`rm` は `is_rm_protected_path` により自動承認しない。未検証の間は session-approved の書き直し（verifier NG 後の再生成）を承認し、検証済みの間は従来どおり write-once（スコープ拡張を block）とする。`--explain` は未検証を "no valid verification marker" として報告する。

根拠: `components/hooks/auto-approve-readonly.sh:90-120`, `components/hooks/auto-approve-readonly.sh:1995-2010`

## 変更履歴（git log より自動生成）

- cdd2bb9 feat(#516): add session-approved verifier with verification marker and hook check
- b5bacb2 feat(#515): separate session-approved and session tmp dir per repository (#521)
- e5ce646 feat(#505): report workflow state in Slack notifications (#506)
- f5538de feat(#485): log only blocked auto-approve decisions and retire the analyzer (#497)
- 6ff841c feat(#484): remove the work-run observability feature (#496)
- 471b3a6 fix(#439): avoid WIP commits on main (#440)
- 6085a27 refactor(#422): separate project and global installation (#423)