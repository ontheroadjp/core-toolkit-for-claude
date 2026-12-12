# components/hooks/cleanup-session.sh specification

## 目的・役割

`components/hooks/cleanup-session.sh` は Stop hook として登録されるスクリプトで、workflow が完了したターンの終了時に `session-approved`・検証マーカー・配送先スナップショットを含むセッション state を削除する。

Stop hook は Claude が出力を返すたびに（ターン終了ごとに）発火する。セッション全体の終了のみを検知するわけではないため、`[workflow-status:complete]` で終わるターンだけを削除の契機にする（issue #539）。

根拠: `components/hooks/cleanup-session.sh:1-5`, `components/hooks/cleanup-session.sh:20-21`

## 動作の概要

1. 共通 helper `workflow_stop_state`（`components/hooks/lib/workflow-status.sh`）で Stop の payload から状態を求める。`complete` 以外（`approval`・`answer`・`subagent`・`none`）は何も削除せず終了する
2. 共有 helper の `session_id_resolve()` でセッション ID を導出する
3. `sessions/<SESSION_ID>/`（repository 別サブディレクトリ `<repo-key>/session-approved` を含む state 全体）を再帰削除する。削除対象は `STATE_ROOT/sessions/` 配下に限定し、SESSION_ID が空なら何もせず、symlink は辿らず unlink のみ行う（issue #515）。他セッションの state は削除しない
4. `CLAUDE_CODE_KIT_SESSION_APPROVED_FILE` 明示指定時はそのファイルも削除する

SESSION_TMP_DIR（`/tmp/claude-code-kit/<SESSION_ID>/<repo-key>/`）は削除しない。保持期間と削除時期は host OS の `/tmp` policy に委ねる。

根拠: `components/hooks/cleanup-session.sh:20-47`

## SESSION_ID 導出ロジック

`components/hooks/lib/session-id.sh` の `session_id_resolve`（`components/hooks/auto-approve-readonly.sh` と共有）を `source` して使う。優先順位:

```
1. CLAUDE_CODE_KIT_SESSION_ID 環境変数
2. CLAUDE_CODE_SESSION_ID 環境変数（Claude Code のセッション ID）
3. payload JSON の session_id（Claude Code が UUID で提供）。Codex の hook（`.codex/hooks/` 経由）では `codex-<sha256sum 先16文字>` に変換する（Bash tool 側の手順5と同じ名前になる。issue #541）
4. transcript_path の sha256sum 先16文字
5. CODEX_THREAD_ID の sha256sum 先16文字
6. fallback: process-${PPID:-$$}（弱い。session-approved を書かない）
```

詳細は `docs/L3_implementation/components/hooks/lib/session-id.sh.md` を参照。

根拠: `components/hooks/cleanup-session.sh:7-24`, `components/hooks/lib/session-id.sh`

## 重要な設計判断

### SESSION_TMP_DIR を Stop hook で削除しない理由

Stop hook はターン終了ごとに発火するため、`/task` → `/docs-sync` → `/git-pr` のようにスキルをまたいで実行する場合、スキル間で Stop hook が走り SESSION_TMP_DIR を削除してしまう。SESSION_TMP_DIR はスキル間の一時的なデータ受け渡し（`pr-body.md`, `pr-title.txt`, `pr-docs-sync-result.md`）に使われるため、Stop hook での削除は不適切。

`cleanup-session.sh` 自体は SESSION_TMP_DIR を削除しない。host OS が実際にいつ削除するかは repository から確定できず、OS の `/tmp` policy を確認する必要がある。session ID ごとに directory を分離する仕様は `components/commands/task.md` などの command workflow が担う。

### workflow が完了したときだけ削除する理由（issue #539）

`session-approved` には `/work` フローで承認されたツールカテゴリとファイルパスが、検証マーカーと配送先スナップショットは `/task` Phase 1 Step 2 で作られ、Phase 2 の `/git-pr` まで使われる。Stop は毎ターン発火するため、以前の「Stop のたびに削除」では、ユーザーへの確認・未達の報告・長い処理の待機などで途中の Stop が入ると、スナップショットごと消えて `/git-pr` が停止した。スナップショットは承認時点の配送先との比較が目的なので、後で取り直すことはできない。

そこで、親が `[workflow-status:complete]` を最終行に書いたターン（tmux の完了アイコン・Slack の完了通知と同じ契機。実行中の subagent がいれば `subagent` 扱いで対象外）の Stop だけで削除する。状態行を書き忘れると削除されないが、安全側（削除が遅れるだけ）である。状態行は AI が書くため偽装され得るが、起きるのは承認状態が消えることだけである。complete に到達しないまま終わったセッション（kill など）の state は削除されず残る（時間ベースの掃除は別 issue）。`components/commands/work.md` の G-0 は issue #261 以降このファイルへ触れず、通常時は Stop hook による absent 状態を前提とする。

## 統合ポイント

- 呼び出し元: Claude Code / Codex CLI の Stop hook として登録（`~/.claude/hooks/` または `~/.codex/hooks/`）
- 呼び出すもの: `components/hooks/lib/session-id.sh` と標準 shell utilities（payload 解釈では helper 経由で `jq` を利用）
- 関連ファイル: `session-approved`（`~/.local/state/claude-code-kit/sessions/<SESSION_ID>/session-approved`）
- SESSION_TMP_DIR: `/tmp/claude-code-kit/<SESSION_ID>/`（削除しない）

## 注意事項

- Stop hook はターン終了ごとに発火する（セッション終了専用ではない）。complete 以外のターンでは何もしない
- fallback (`process-${PPID}`) は弱い識別子であり、対応する process-scoped path が削除対象になる
- `rmdir` は空ディレクトリのみ削除。sessions ディレクトリに他のセッションのファイルが残っていれば失敗するが、`|| true` で無視する
- issue #210 により `${STATE_ROOT}/current-session-approved-path`（グローバル共有ポインタファイル）への書き込みは廃止された。詳細は `docs/L3_implementation/components/hooks/auto_approve_readonly.md` の「グローバル共有ポインタファイルの廃止」を参照

## 変更履歴（git log より自動生成）

- 6ec8079 feat(#515): separate session-approved and session tmp dir per repository
- 6085a27 refactor(#422): separate project and global installation (#423)
