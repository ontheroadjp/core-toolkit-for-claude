# scripts/README.md

## 目的・役割

ログ分析用 Python スクリプトの一覧、実行方法、配布用 shell scripts および global status line 資産の配置を説明する。根拠: `scripts/README.md`, `install.sh`, `install_global.sh`。

## 動作と統合

月次ログ分析には `scripts/analyze_access.py`、`scripts/analyze_auto_approve.py`、`scripts/analyze_token_usage.py` と `scripts/lib/analyze_common.py`、work-run 分析には `scripts/analyze_work_runs.py` を使用する。配布する shell scripts は `components/scripts/`、global 資産は `components_global/scripts/` に配置する。Python テストは `uv run --locked pytest -q tests/scripts/` で実行する。根拠: `scripts/README.md`, `pyproject.toml`, `install.sh`, `install_global.sh`。
