# scripts/

このディレクトリには、このリポジトリで使用する Python スクリプトを置く。現在はログ分析スクリプトがある。対象リポジトリに配布する shell スクリプトは `components/scripts/`、ユーザー環境全体に導入する status line の資産は `components_global/scripts/` に置く。

## ファイル一覧

| ファイル | 用途 |
|---|---|
| `aggregate_native_logs.py` | Claude Code / Codex の native log を ISO 週で集計し `logs/native-weekly/summary.jsonl` に追記する |
| `lib/analyze_common.py` | `aggregate_native_logs.py` が使う repo root 解決と JSON 出力の共通処理 |

## 配布用スクリプト

project-local の shell スクリプトは [Project-local スクリプトの利用ガイド](project_scripts.md)、global の status line は [Global スクリプトの利用ガイド](global_scripts.md) を参照する。

## テスト

```bash
uv sync --locked
uv run --locked pytest -q tests/scripts/
```

## native log の週次集計

```bash
python3 scripts/aggregate_native_logs.py            # 直前の完了週を追記
python3 scripts/aggregate_native_logs.py --check    # 欠週を表示（書き込まず、あれば終了コード1）
python3 scripts/aggregate_native_logs.py --backfill # 要約に未記録の完了週をすべて追記
```

`--week YYYY-Www` で完了済みの特定週を指定できる。要約は追記専用で、同じ `(week, agent, model, repo)` は再実行しても重複しない。トークン・cache ratio・セッション数・turn 数は両エージェントで取得し、`duplicate_reads` と `steps_to_first_read` は Claude Code のみ（Codex は構造化された read イベントが無いため `null`）。model・cwd が解決できない、または turn が無いセッションは行にせず、理由つきで `skipped_sessions` に報告する。native log の保持期間は短いため、`--check` を定期的に実行して欠週を回復する。
