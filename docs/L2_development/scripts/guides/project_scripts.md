# Project-local スクリプトの利用ガイド

`components/scripts/` は対象リポジトリごとにインストールする shell スクリプトを保持する。`install.sh` は選択した agent の `.claude/scripts/` または `.codex/scripts/` にリンクする。根拠: `install.sh`, `components/scripts/`。

| スクリプト | 用途 |
|---|---|
| `link-worktree-untracked.sh` | `/work-multi` の worktree に必要な untracked・ignored path を準備する |
| `worktree-status.sh` | 現在セッションが記録したリンク等を除外して status を取得する |
| `rename-thread.sh` | Claude Code の会話スレッド名を更新する |
| `work-run-events.sh` | `/work` の構造化イベントを best-effort で記録する |
| `show-token-usage.sh` | ローカルの token usage ログを集計・表示する |

worktree の準備や書き込み境界は `components/commands/work-multi.md`、work-run event の契約は `components/commands/work.md` を参照する。各スクリプトの実装仕様は `docs/L3_implementation/components/scripts/` にある。

## 利用例

対象リポジトリで Codex CLI のインストール後に status を確認する例:

```bash
bash .codex/scripts/worktree-status.sh
```

worktree の準備・リンク操作は上記の `/work-multi` の仕様に従う。token usage の集計例:

```bash
bash .codex/scripts/show-token-usage.sh --all --sum
```
