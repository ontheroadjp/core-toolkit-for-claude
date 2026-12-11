# Project-local スクリプトの利用ガイド

`components/scripts/` は対象リポジトリごとにインストールする shell スクリプトを保持する。`install.sh` は選択した agent の `.claude/scripts/` または `.codex/scripts/` にリンクする。根拠: `install.sh`, `components/scripts/`。

| スクリプト | 用途 |
|---|---|
| `link-worktree-untracked.sh` | `/work-multi` の worktree に必要な untracked・ignored path を準備する |
| `worktree-status.sh` | 現在セッションが記録したリンク等を除外して status を取得する |
| `rename-thread.sh` | Claude Code の会話スレッド名を更新する |
| `check-delivery-snapshot.sh` | verifier が固定した配送先スナップショット（GitHub 対象 repository・base・push 先・push 関連設定・タグ/サブモジュールの有無）と現在値を比較し、不一致なら停止させる（`--emit` で現在値を出力） |
| `verify-session-approved.sh` | AI が書いた session-approved を承認範囲ブロックと照合し、固定の後続 entry を追記して検証マーカーを書く |

worktree の準備や書き込み境界は `components/commands/work-multi.md` を参照する。各スクリプトの実装仕様は `docs/L3_implementation/components/scripts/` にある。

## 利用例

対象リポジトリで Codex CLI のインストール後に status を確認する例:

```bash
bash .codex/scripts/worktree-status.sh
```

worktree の準備・リンク操作は上記の `/work-multi` の仕様に従う。

`/task` Step 2 の承認後に session-approved を検証する例（結果は `OK` / `NG: ...` / `STOP: ...` の1行。終了コード 0 / 1 / 3、環境不備は 2）:

```bash
bash .claude/scripts/verify-session-approved.sh 516
```

承認範囲ブロックは `bash .claude/hooks/lib/session-paths.sh approved-scope` が返す session tmp 配下の `approved-scope.txt` に置く。hook はこのスクリプトが書く検証マーカー（`session-approved.verified`）が有効な間だけ session-approved を参照する。
