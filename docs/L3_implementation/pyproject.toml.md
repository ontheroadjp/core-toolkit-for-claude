# pyproject.toml

## 目的・役割

Python テスト用の pytest を development dependency として宣言する。`uv.lock` に依存関係を記録し、`uv sync --locked` で `.venv/` を構築、`uv run --locked pytest tests/scripts/` で実行する。`.venv/` は Git の管理対象外である。根拠: `pyproject.toml:1-11`, `uv.lock`, `.gitignore`, `README.md`。
