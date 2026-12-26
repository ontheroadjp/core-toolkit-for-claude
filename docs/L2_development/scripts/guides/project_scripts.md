# Project-local スクリプトの利用ガイド

`components/scripts/` は対象リポジトリごとにインストールする shell スクリプトを保持する。`install.sh` は `.claude/scripts/` と `.codex/scripts/` の両方にリンクする。根拠: `install.sh`, `components/scripts/`。

| スクリプト | 用途 |
|---|---|
| `link-worktree-untracked.sh` | `/work-multi` の worktree に必要な untracked・ignored path の symlink や per-worktree venv を準備する |
| `worktree-status.sh` | 現在セッションが記録したリンク・venv を除外して status を取得する |
| `container-worker.sh` | `/work --container` の worker を、対象リポジトリに範囲を限定したコンテナ内で起動・再開する |
| `rename-thread.sh` | Claude Code の会話スレッド名を更新する |
| `check-delivery-snapshot.sh` | verifier が固定した配送先スナップショット（GitHub 対象 repository・base・push 先・push 関連設定・サブモジュールの有無）と現在値を比較し、不一致なら停止させる（`--emit` で現在値を出力） |
| `select-patch-merge-path.sh` | `/patch` の変更を `/patch-merge`・`/review-merge`・`/task` のどれで扱うか判定する |
| `merge-pr.sh` | CI を待ち、head SHA を固定して squash merge し、ローカル `main` を同期して、merge 済みの作業ブランチを削除する |
| `verify-session-approved.sh` | 承認範囲ブロック（`approved-scope.txt`）を検証して `session-approved` を生成・照合し、検証マーカーと配送先スナップショットを固定する（`release` で Phase 1 ガード終了、`amend` で再承認後の再構築） |

worktree の準備や書き込み境界は `components/commands/work-multi.md` を、実装仕様の概要は `docs/L3_implementation/specification_summary.md` を参照する。

## 利用例

対象リポジトリで Codex CLI のインストール後に status を確認する例:

```bash
bash .codex/scripts/worktree-status.sh
```

worktree の準備・リンク操作は上記の `/work-multi` の仕様に従う。

`/task` Step 2 の承認後に承認範囲を検証する例（結果は `OK` / `NG: ...` / `STOP: ...` の 1 行。終了コード 0 / 1 / 3、環境不備は 2）:

```bash
bash .claude/scripts/verify-session-approved.sh
```

承認範囲ブロックは `bash .claude/hooks/lib/session-paths.sh approved-scope` が返す session tmp 配下の `approved-scope.txt` に置く。hook はこのスクリプトが書く検証マーカー（`session-approved.verified`）が有効な間だけ `session-approved` を参照する。

`select-patch-merge-path.sh` と `merge-pr.sh` は、通常は command が toolkit の `origin/main` から取り出して実行する（手順: `components/commands/patch-merge.md`）。現在のブランチの判定結果だけを手元で確認する例:

```bash
bash .claude/scripts/select-patch-merge-path.sh
```

## コンテナ worker の準備と利用

Docker と `jq` が必要である。最初に一度、対象リポジトリで次を実行する。`login` は対話できる端末で行う。

```bash
bash .claude/scripts/container-worker.sh build
bash .claude/scripts/container-worker.sh login
```

- `build` はホストと同じ版の Claude Code を入れる。Dockerfile を変更した場合や、Claude Code を更新する場合は再実行する。
- ログインと会話履歴は named volume `claude-code-kit-worker-config` に保存され、ホストの `~/.claude` とは独立している。

以降は `/work --container #N` で使う。`start` と `resume` は `/task-manager` が実行する。コンテナの状態が `LEFT BEHIND` または `UNKNOWN` と報告された場合や、強制終了した場合は、対象リポジトリで除去する。Docker に確認できない間、`stop` はエラーで終わる。

```bash
bash .claude/scripts/container-worker.sh stop
```

根拠: `components/scripts/container-worker.sh`, `components/container/Dockerfile`
