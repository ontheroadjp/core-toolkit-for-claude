# scripts/

このディレクトリには、ツールキットのログを分析する Python スクリプトを置く。対象リポジトリに配布する shell スクリプトは `components/scripts/`、ユーザー環境全体に導入する status line の資産は `components_global/scripts/` に置く。

## ファイル一覧

| ファイル | 用途 |
|---|---|
| `analyze_access.py` | `logs/access/*.log` を集計し JSON を出力する |
| `analyze_auto_approve.py` | `logs/auto-approve/*.log` を集計し JSON を出力する |
| `analyze_token_usage.py` | `logs/token-usage/*.log` を集計し JSON を出力する |
| `analyze_work_runs.py` | work-run の JSONL を集計し、状態・時間・issue/session の関連を JSON で出力する |
| `lib/analyze_common.py` | 月次ログを集計する3スクリプトの共通処理 |

## 月次ログの分析

3つの `analyze_<type>.py` は toolkit リポジトリの `logs/` 配下を読み、集計結果を JSON で標準出力する。HTML レポートと分析文は `/analyze-access`・`/analyze-auto-approve`・`/analyze-token-usage` が担当する。

```bash
python3 scripts/analyze_access.py
python3 scripts/analyze_auto_approve.py --month 2026-08
python3 scripts/analyze_token_usage.py --all
```

`--month YYYY-MM` は指定月、`--all` は全月を対象とし、省略時は利用可能な最新月を対象とする。token usage はセッションごとの累積行を最終行で重複排除する。

## work-run の分析

```bash
python3 scripts/analyze_work_runs.py logs/work-runs
```

JSONL を記録する `work-run-events.sh` は `components/scripts/` にある。イベントの schema と best-effort 契約は `components/commands/work.md` を参照する。

## 配布用スクリプト

`components/scripts/` には worktree の補助、会話スレッド名の更新、トークン使用量表示、work-run 記録の shell スクリプトがある。`install.sh` はこれらを選択した agent の project-local `.claude/scripts/` または `.codex/scripts/` にリンクする。

status line は別の `install_global.sh` で導入する。詳細と再インストール手順はリポジトリルートの `README.md` を参照する。

## テスト

```bash
uv sync --locked
uv run --locked pytest -q tests/scripts/
```
